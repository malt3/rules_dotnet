"""Data ownership for self-contained directory publishes."""

load("@rules_runfiles_group//runfiles_group:identity_packager.bzl", "RunfilesGroupIdentityInfo", "runfiles_groups_identity_aspect")
load("@rules_runfiles_group//runfiles_group:packager.bzl", "packager")
load("//dotnet/private:providers.bzl", "DotnetAssemblyRuntimeInfo")

_DataInfo = provider(
    doc = "The data dependencies reachable through a publish's binary.",
    fields = {"edges": "Transitive data edges, with their contributing assembly."},
)

def _propagate(ctx):
    # Stop at the data dependency. Its own describer decides how to traverse it.
    attrs = getattr(ctx.rule.attr, "_publish_data_attrs", None)
    return attrs.value if attrs else []

def _collect_data(target, ctx):
    if DotnetAssemblyRuntimeInfo not in target or not hasattr(ctx.rule.attr, "_publish_data_attrs"):
        return []
    direct = []
    for dep in ctx.rule.attr.data:
        info = dep[RunfilesGroupIdentityInfo] if RunfilesGroupIdentityInfo in dep else None
        direct.append((dep.label, dep[DefaultInfo].files, info))
    deps = getattr(ctx.rule.attr, "deps", [])
    return [_DataInfo(edges = depset(
        [(target[DotnetAssemblyRuntimeInfo], tuple(direct))] if direct else [],
        transitive = [dep[_DataInfo].edges for dep in deps if _DataInfo in dep],
    ))]

# Only publish_binary needs this traversal. Keep normal assembly builds independent
# of any runfiles describers attached to arbitrary data dependencies.
publish_data_aspect = aspect(
    implementation = _collect_data,
    attr_aspects = _propagate,
    requires = [runfiles_groups_identity_aspect],
)

def _metadata(parts):
    # All projected pieces have one contributor (this publish). Apply the
    # same per-contributor metadata rules as rules_runfiles_group.
    kinds = [part.kind for part in parts if part.kind]
    affinities = [part.merge_affinity for part in parts if part.merge_affinity]
    weights = [part.weight for part in parts if part.weight != None]
    return struct(
        rank = min([part.rank for part in parts]),
        kind = min(kinds) if kinds else "",
        merge_affinity = min(affinities) if affinities else "",
        weight = max(weights) if weights else None,
        do_not_merge = any([part.do_not_merge for part in parts]),
    )

def _project_edge(label, outputs, info, effective, owners, parts):
    # .NET consumes ctx.files.data. A dependency's default runfiles may
    # include additional files and links that do not travel on this edge.
    shipped = {file: True for file in outputs.to_list() if file in effective}
    candidate = (1, str(label), label)
    for file in shipped:
        if file not in owners or candidate < owners[file]:
            owners[file] = candidate
    if not shipped or info == None or info.fallback != None:
        return
    for partial in depset(transitive = [info.owned, info.shared]).to_list():
        candidate = (0, str(partial.name), partial.name)
        matched = False
        for file in packager.files(partial.handle).to_list():
            if file in shipped:
                matched = True
                if candidate < owners[file]:
                    owners[file] = candidate
        if matched:
            parts.setdefault(partial.name, []).append(partial)

def project_data(binary, assemblies, data):
    """Projects the chosen runtime variants onto the publish's actual data.

    Args:
        binary: The configured binary selected by the publish transition.
        assemblies: Assembly runtime providers chosen by the publish.
        data: Files at the effective runfiles destinations.

    Returns:
        A File-to-group map and metadata for each described group.
    """
    if _DataInfo not in binary:
        return {}, {}
    selected = {assembly: True for assembly in assemblies if assembly.data}
    effective = {file: True for file in data}

    # Prefer described claims, then break ties by canonical group name.
    owners = {}
    parts = {}
    for assembly, edges in binary[_DataInfo].edges.to_list():
        if assembly not in selected:
            continue

        for label, outputs, info in edges:
            _project_edge(label, outputs, info, effective, owners, parts)
    names = {file: owner[2] for file, owner in owners.items()}
    return names, {name: _metadata(claims) for name, claims in parts.items()}
