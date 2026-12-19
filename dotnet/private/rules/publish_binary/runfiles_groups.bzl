"""Ownership of files shipped by a Linux self-contained directory publish."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")

PublishGroupsInfo = provider(doc = "The grouped runfiles and adjacent publish artifacts.", fields = {
    "files": "Layer name to depset of actual default runfiles.",
    "fine_groups": "Projected data group names, file depsets and optional metadata.",
    "data_layers": "Original four-layer placement for each data file.",
    "apphost_runfile": "Whether the apphost is visible inside its own runfiles tree.",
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

    # Sibling-only layers are materialized separately by the publish adapter.
    # An empty runfiles group would still consume a packager's layer budget.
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
            if files
        ] + [
            describe.entry(
                name = name,
                content = files,
                kind = details.kind if details else "",
                rank = details.rank if details else describe.RANK_EXECUTABLE - 1,
                do_not_merge = details.do_not_merge if details else False,
                weight = details.weight if details else None,
                merge_affinity = details.merge_affinity if details else "",
            )
            for name, files, details in target[PublishGroupsInfo].fine_groups
        ],
        executable_group = target.label,
    )

publish_group_describer = describe.make_describer_rule(describe = _describe)
