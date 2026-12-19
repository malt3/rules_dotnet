"""Materializes the described groups at their .NET publish destinations on Linux."""

load("@rules_dotnet//dotnet/private:common.bzl", "to_rlocation_path")
load("@rules_dotnet//dotnet/private/rules/publish_binary:copy_script.bzl", "render_copy_script")
load("@rules_dotnet//dotnet/private/rules/publish_binary:runfiles_groups.bzl", "PublishGroupsInfo")
load("@rules_runfiles_group//runfiles_group:identity_packager.bzl", "RunfilesGroupIdentityInfo", "runfiles_groups_identity_aspect")
load("@rules_runfiles_group//runfiles_group:packager.bzl", "packager")

def _layout(ctx):
    target = ctx.attr.publish
    default = target[DefaultInfo]
    host = default.files_to_run.executable
    root = host.basename + ".runfiles/"
    resolved = packager.finalize(
        ctx,
        target[RunfilesGroupIdentityInfo],
        packager.IDENTITY_OPS,
        aspect_hints = [],
    )
    publish = target[PublishGroupsInfo]
    directories = {}
    for group in resolved.groups:
        layer = "app" if group.name == resolved.executable_group else group.name.split("#")[1]
        directory = ctx.actions.declare_directory(ctx.label.name + "/" + layer)
        # Publish-relative siblings sit beside the apphost. Only the described
        # runfiles use rlocation paths beneath its runfiles directory.
        copies = [(source, directory.path + "/" + path) for path, source in publish.siblings[layer]]
        for file in packager.files(group.handle).to_list():
            rlocation = to_rlocation_path(ctx, file)
            copies.append((file, directory.path + "/" + root + rlocation))
        if group.name == resolved.executable_group:
            # The legacy layers use the transitioned binary's mapping twice.
            # The publish target's own mapping can have different contents.
            mapping = publish.repo_mapping
            if mapping:
                for path in [root + "_repo_mapping", host.basename + ".repo_mapping"]:
                    copies.append((mapping, directory.path + "/" + path))
        ctx.actions.run_shell(
            inputs = depset([file for file, _ in copies]),
            outputs = [directory],
            command = "\n".join(render_copy_script(copies, is_windows = False, directories = [directory.path])),
            mnemonic = "DotnetDescribedLayer",
        )
        directories[layer + "_layer"] = depset([directory])
    return [
        DefaultInfo(files = depset(transitive = directories.values())),
        OutputGroupInfo(**directories),
    ]

group_layout = rule(
    implementation = _layout,
    attrs = {
        "publish": attr.label(
            mandatory = True,
            providers = [PublishGroupsInfo],
            aspects = [runfiles_groups_identity_aspect],
        ),
    },
)
