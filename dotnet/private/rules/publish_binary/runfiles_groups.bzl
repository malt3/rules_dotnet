"""Ownership of files shipped by a Linux self-contained directory publish."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")

PublishGroupsInfo = provider(fields = {
    "files": "Layer name to depset of actual default runfiles.",
    "siblings": "Layer name to (publish-relative destination, source File) pairs.",
    "repo_mapping": "Binary repository mapping used by the existing container layers, if present.",
})

def _describe(target, _ctx):
    if PublishGroupsInfo not in target:
        return None

    groups = target[PublishGroupsInfo].files
    ranks = {
        "runtime": describe.RANK_FOUNDATION,
        "third_party": describe.RANK_SHARED_DEPS,
        "first_party": describe.RANK_EXECUTABLE - 1,
        "app": describe.RANK_EXECUTABLE,
    }
    return describe.node(
        add = [
            describe.entry(
                name = target.label if layer == "app" else "rules_dotnet#" + layer,
                content = files,
                kind = "foundation" if layer == "runtime" else "first_party" if layer == "app" else layer,
                rank = ranks[layer],
                do_not_merge = layer == "runtime",
                merge_affinity = "rules_dotnet",
            )
            for layer, files in groups.items()
        ],
        executable_group = target.label,
    )

publish_group_describer = describe.make_describer_rule(describe = _describe)
