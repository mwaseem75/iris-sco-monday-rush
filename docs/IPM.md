# IPM package

Monday Rush is an IPM module named `monday-rush`, version `1.0.0`. The manifest is
[`module.xml`](../module.xml) in the repository root. The image installs the IPM client (version
0.10.11) while it is built, so `zpm` works in the running container.

## What the module needs

The module is the add-on, not SCO. It expects a Supply Chain Orchestrator container with the
17 contest tables loaded and the `WeatherReading` custom object (`scripts/weather-object.json`),
because the classes use that object. The Monday Rush image has both. A bare SCO container has
neither, so there the module does not compile.

## Load it from a local copy (tested)

The check that CI runs, and that you can run yourself with the stack up:

```bash
bash scripts/ipm-load.sh                                           # Linux, macOS, Git Bash
powershell -ExecutionPolicy Bypass -File scripts\ipm-load.ps1      # Windows
```

It copies the module (`module.xml`, `src`, `web`, `kpi`, `python`, `docs/openapi.yaml`) to
`/external/ipm` inside the container, then runs, in namespace SC:

```
zpm "load /external/ipm"
do ##class(MondayRush.Package).Install($system.Util.ManagerDirectory()_"monday-rush/")
```

The first line loads and compiles the classes and copies the files. The second sets up what cannot
run inside the transaction of a load: web applications, cubes (most of a minute), KPIs, the weather
and WhatsApp production items, the SQL views and the sync task. The script then checks that
`zpm "list"` shows `monday-rush` and that the Monday page answers. `scripts/install.sh --ipm` runs the
same thing after the normal install.

## Install it from the registry (not tested yet)

Once the module is listed on the Open Exchange, in a Monday Rush container:

```
iris session iris -U SC
zpm "install monday-rush"
do ##class(MondayRush.Package).Install($system.Util.ManagerDirectory()_"monday-rush/")
```

The image has already added the community registry (`https://pm.community.intersystems.com/`) to
IPM, so no `repo` command is needed. **This path has not been run**, because the module is not in
the registry yet. What is tested is the local load above, which uses the same manifest and the same
steps.

## Versioning

`<Version>` in `module.xml` follows semantic versioning. Raise it for every release and publish the
release under a matching tag. A new version needs a new tag; the registry does not accept the same
version twice.

## Building the package

IPM builds nothing for a source module: the registry takes the repository at the release tag and
packs the resources named in `module.xml` (`MondayRush.PKG`, and the folders `web/`, `kpi/`,
`python/mondayrush/` and `docs/openapi.yaml`, which are copied under the manager directory). To see
what a release contains, run `zpm "monday-rush package"` after a local load; it writes the
archive.

## The IPM client in the image

`docker/build-app.sh` removes a leftover `%IPM.*` routine mapping from SCO's image (with it in place
the client installer stops with "'Name' key value of 'zpm' was not found"), then runs the documented
installer from the community registry with a fixed version. `--build-arg IPM_VERSION=...` changes
the version. If the registry cannot be reached during the build, the build prints a warning and
carries on: the app does not need IPM, but `zpm` is then missing and the self-check says so.
