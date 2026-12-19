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
    copies_by_layer = {layer: list(entries) for layer, entries in publish.siblings.items()}

    # A declared symlink can point to another output in the original layer.
    # cp dereferences it, so that layer's inputs must be in the same sandbox.
    original_inputs = {layer: [file for _, file in entries] for layer, entries in publish.siblings.items()}
    link_inputs = {
        layer: {layer: True}
        for layer, files in original_inputs.items()
        if any([file.is_symlink for file in files])
    }
    selected = dict(ctx.attr.data_layers)
    for group in resolved.groups:
        name = packager.name_str(group)
        for file in packager.files(group.handle).to_list():
            if file in publish.data_layers:
                original = publish.data_layers[file]
                layer = ctx.attr.data_layers.get(name, original)
                selected.pop(name, None)
                if not layer or "/" in layer or layer in [".", ".."]:
                    fail("Expected a layer name for {}, got {}".format(name, repr(layer)))
            else:
                # A data ancestor may mask the runfiles copy. The executable
                # beside the DLL is already included in publish.siblings.
                if file == host and not publish.apphost_runfile:
                    continue
                original = "app"
                layer = original
            original_inputs[original].append(file)
            if file.is_symlink:
                link_inputs.setdefault(layer, {})[original] = True
            copies_by_layer.setdefault(layer, []).append((root + to_rlocation_path(ctx, file), file))
    if selected:
        fail("Unknown data groups: {}".format(sorted(selected)))
    if publish.repo_mapping:
        for path in [root + "_repo_mapping", host.basename + ".repo_mapping"]:
            copies_by_layer["app"].append((path, publish.repo_mapping))
    original_sets = {layer: depset(inputs) for layer, inputs in original_inputs.items()}
    for layer, entries in copies_by_layer.items():
        directory = ctx.actions.declare_directory(ctx.label.name + "/" + layer)
        copies = [(source, directory.path + "/" + path) for path, source in entries]

        # Match the publish layers: equivalent dependency orders share one copy action.
        copies = sorted(copies, key = lambda copy: copy[1])
        ctx.actions.run_shell(
            inputs = depset(
                [file for file, _ in copies],
                transitive = [original_sets[key] for key in link_inputs.get(layer, {})],
            ),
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
        "data_layers": attr.string_dict(
            doc = "Optional canonical data group name to output layer. Unlisted data keeps its publish layer.",
        ),
        "publish": attr.label(
            mandatory = True,
            providers = [PublishGroupsInfo],
            aspects = [runfiles_groups_identity_aspect],
        ),
    },
)
