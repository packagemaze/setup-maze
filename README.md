# setup-maze

[PackageMaze](https://www.packagemaze.com/) is a private package registry for
npm and PyPI. It hosts the packages you publish, serves public packages from
npmjs.com and PyPI under the rules you set, and keeps a record of every version
it delivers.

GitHub Action that installs the PackageMaze `maze` CLI from
[`packagemaze/maze-cli`](https://github.com/packagemaze/maze-cli) releases.

If a coding agent is setting up PackageMaze for you, point it at the
[Agent quickstart](https://www.packagemaze.com/docs/agent-quickstart/).
[Connect your agent](https://www.packagemaze.com/docs/connect-your-agent/)
explains how to give an agent direct access to PackageMaze.

By default, setup-maze only installs the CLI and adds it to `PATH`.

```yaml
permissions:
  contents: read

steps:
  - uses: packagemaze/setup-maze@v0.0.20
  - run: maze version
```

If your workflow needs PackageMaze access, pass a Feed to request a token during
setup. The action exposes that token as `steps.<id>.outputs.token`. Your
project or workflow still owns npm, pnpm, yarn, bun, pip, uv, and Poetry
configuration.

```yaml
permissions:
  contents: read
  id-token: write

steps:
  - id: maze
    uses: packagemaze/setup-maze@v0.0.20
    with:
      feed: <organization>/<feed>
      purpose: install

  # Assumes your project .npmrc points the registry at PackageMaze.
  - run: npm ci
    env:
      NODE_AUTH_TOKEN: ${{ steps.maze.outputs.token }}
```

Successful exchanges also expose the Organization-scoped `build_number` and
canonical server-derived `build_url`. Logs can name `Build #<number>`, and a
human or Agent can follow the URL directly without constructing a route from an
internal identifier. Never derive either value from `setup_invocation_id`.
Both outputs are empty when the action reaches an older PackageMaze server
during rollout.

Docker image builds use the same one-token-per-step model, but setup-maze
packages the token as a BuildKit secret bundle instead of exposing a plain token
output. Use one setup-maze step for the Docker build Feed and mount the
generated secret only for the package-client `RUN` instruction. The generated
package-client config uses the Feed Base URL returned by PackageMaze during
token exchange. Install and publish access rules do not cover Docker image
build tokens; configure a separate PackageMaze GitHub Actions access rule with
`purpose: docker-build` for the Feed.

```yaml
permissions:
  contents: read
  id-token: write

steps:
  - uses: actions/checkout@v6

  - id: maze-docker
    uses: packagemaze/setup-maze@v0.0.20
    with:
      feed: <organization>/<feed>
      purpose: docker-build

  - uses: docker/build-push-action@v7
    with:
      context: .
      file: Dockerfile
      secret-files: ${{ steps.maze-docker.outputs.secret_files }}

  - if: always()
    run: rm -f "$PACKAGE_MAZE_DOCKER_SECRET"
    env:
      PACKAGE_MAZE_DOCKER_SECRET: ${{ steps.maze-docker.outputs.secret_path }}
```

```dockerfile
# syntax=docker/dockerfile:1.7
RUN --mount=type=secret,id=packagemaze_npm \
    . /run/secrets/packagemaze_npm && pnpm install --frozen-lockfile
```

For PyPI Feeds, mount `packagemaze_pypi`:

```dockerfile
# syntax=docker/dockerfile:1.7
RUN --mount=type=secret,id=packagemaze_pypi \
    . /run/secrets/packagemaze_pypi && pip install -r requirements.txt
```

For NuGet Feeds, mount `packagemaze_nuget`:

```dockerfile
# syntax=docker/dockerfile:1.7
RUN --mount=type=secret,id=packagemaze_nuget,required=true \
    . /run/secrets/packagemaze_nuget && dotnet restore
```

For Maven Feeds, mount `packagemaze_maven`. Maven must be 3.9 or later:

```dockerfile
# syntax=docker/dockerfile:1.7
RUN --mount=type=secret,id=packagemaze_maven,required=true \
    . /run/secrets/packagemaze_maven && mvn package
```

Gradle needs the init script of the bundle on its command line. Without it,
Gradle uses the repositories of the project:

```dockerfile
# syntax=docker/dockerfile:1.7
RUN --mount=type=secret,id=packagemaze_maven,required=true \
    . /run/secrets/packagemaze_maven && ./gradlew --no-daemon --init-script "$MAZE_GRADLE_INIT_SCRIPT" build
```

The generated PyPI bundle also exports pip and `uv pip` index settings for the
same PackageMaze Feed during that `RUN` instruction. npm and PyPI bundles do not
expose a generic `MAZE_TOKEN` environment variable. NuGet and Maven bundles do,
because the configuration they write refers to it.

After sourcing a generated Docker bundle, let that bundle own package-client
configuration for the `RUN`. Do not reset its exported config environment
variables or pass registry/index/config flags such as `--userconfig`,
`--registry`, `--@scope:registry`, `--index-url`, `--extra-index-url`,
`--default-index`, `--index`, `--no-index`, `--find-links`, `--configfile`,
`--source`, or Maven's `-s` and `-gs`.

Docker bundles currently complete npm/pnpm installs for npm Feeds, pip or
`uv pip` installs for PyPI Feeds, `dotnet restore` for NuGet Feeds, and Maven and
Gradle builds for Maven Feeds. `uv sync`, Yarn, Bun, Poetry, and PDM Docker
installs need first-class bundle support before PackageMaze can treat them as
complete.

If one Docker build needs multiple PackageMaze Feeds, keep one setup-maze step
per Feed and list each `secret_files` output directly under the same
`secret-files: |` block:

```yaml
- id: maze-npm-docker
  uses: packagemaze/setup-maze@v0.0.20
  with:
    feed: <organization>/<npm-feed>
    purpose: docker-build
- id: maze-pypi-docker
  uses: packagemaze/setup-maze@v0.0.20
  with:
    feed: <organization>/<pypi-feed>
    purpose: docker-build
- uses: docker/build-push-action@v7
  with:
    context: .
    file: Dockerfile
    secret-files: |
      ${{ steps.maze-npm-docker.outputs.secret_files }}
      ${{ steps.maze-pypi-docker.outputs.secret_files }}
```

If one Dockerfile `RUN` sources more than one generated bundle, setup-maze uses
shared cleanup so every tokenized temp config is removed before that layer is
committed.
After the Docker build, remove each setup-maze step's runner-side `secret_path`
output.

For target-specific Docker builds, PackageMaze review currently fails closed
because it cannot prove which Dockerfile stages are reached. To be review-ready,
either use a non-target build or pass all generated bundle outputs required
anywhere in that Dockerfile to each target-specific build.

If one Docker build needs two Feeds that use the same Artifact Protocol, keep
one setup-maze step per Feed and give each step a distinct lowercase,
protocol-matched `secret-id`, such as `packagemaze_npm_web` and
`packagemaze_npm_admin`, `packagemaze_nuget_<name>`, or `packagemaze_maven_<name>`.
Use those ids in the matching Dockerfile mounts.

A publish token is for one Feed and publishes any package there:

```yaml
permissions:
  contents: read
  id-token: write

steps:
  - id: maze
    uses: packagemaze/setup-maze@v0.0.20
    with:
      feed: <organization>/<feed>
      purpose: publish

  - run: npm publish
    env:
      NODE_AUTH_TOKEN: ${{ steps.maze.outputs.token }}
```

Python package workflows can use the same token output with project-owned pip,
uv, or Poetry configuration:

```yaml
permissions:
  contents: read
  id-token: write

steps:
  - id: maze
    uses: packagemaze/setup-maze@v0.0.20
    with:
      feed: <organization>/<feed>

  - run: pip install -r requirements.txt
    env:
      PIP_INDEX_URL: https://__token__:${{ steps.maze.outputs.token }}@pkg.packagemaze.com/<organization>/<feed>/simple/
```

.NET projects restore from a NuGet Feed in the same way. This example assumes
that your project `nuget.config` names the Feed and reads the token from
`MAZE_TOKEN`:

```yaml
permissions:
  contents: read
  id-token: write

steps:
  - uses: actions/checkout@d23441a48e516b6c34aea4fa41551a30e30af803 # v6.1.0
  - id: packagemaze-token
    uses: packagemaze/setup-maze@v0.0.20
    with:
      feed: <organization>/<nuget-feed>
      purpose: install
  - run: dotnet restore
    env:
      MAZE_TOKEN: ${{ steps.packagemaze-token.outputs.token }}
  - run: dotnet build --no-restore
```

To publish, `NuGet/login` signs in with the job's identity, so the job stores no
API key. Add these steps after `actions/checkout` and the `packagemaze-token`
step above:

```yaml
- run: dotnet pack --configuration Release --output nupkgs
  env:
    MAZE_TOKEN: ${{ steps.packagemaze-token.outputs.token }}
- uses: NuGet/login@v1
  id: packagemaze
  with:
    user: packagemaze
    token-service-url: https://pkg.packagemaze.com/<organization>/<nuget-feed>/api/v2/token
    audience: https://api.packagemaze.com
- run: dotnet nuget push "nupkgs/*.nupkg" --source https://pkg.packagemaze.com/<organization>/<nuget-feed>/v3/push --api-key ${{ steps.packagemaze.outputs.NUGET_API_KEY }}
```

Maven and Gradle builds install from a Maven Feed. This example assumes that
your project's Maven settings or `settings.gradle` name the Feed and read the
token from `MAZE_TOKEN`. For Gradle, run `./gradlew build` instead of `mvn verify`:

```yaml
permissions:
  contents: read
  id-token: write

steps:
  - uses: actions/checkout@d23441a48e516b6c34aea4fa41551a30e30af803 # v6.1.0
  - id: packagemaze-token
    uses: packagemaze/setup-maze@v0.0.20
    with:
      feed: <organization>/<maven-feed>
      purpose: install
  - name: Build
    run: mvn verify
    env:
      MAZE_TOKEN: ${{ steps.packagemaze-token.outputs.token }}
```

`maze publish` publishes the files of a build. For Maven, let the build write its
release into an empty folder with the install token, then publish that folder
with a publish token. Add these steps after the build above:

```yaml
- run: mvn deploy -DaltDeploymentRepository=local::file:./target/staging
  env:
    MAZE_TOKEN: ${{ steps.packagemaze-token.outputs.token }}
- id: packagemaze-publish-token
  uses: packagemaze/setup-maze@v0.0.20
  with:
    feed: <organization>/<maven-feed>
    purpose: publish
- run: maze publish target/staging --feed <organization>/<maven-feed>
  env:
    MAZE_TOKEN: ${{ steps.packagemaze-publish-token.outputs.token }}
```

For .NET packages, name the files:
`maze publish nupkgs/*.nupkg --feed <organization>/<nuget-feed>`.

If a single job needs multiple Feeds of one Organization for `install` or `test`,
pass `feeds` (newline- or comma-separated, up to 20 Feeds) to obtain one Token
that covers all of them:

```yaml
permissions:
  contents: read
  id-token: write

steps:
  - id: maze
    uses: packagemaze/setup-maze@v0.0.20
    with:
      feeds: |
        <organization>/npm
        <organization>/pypi
      purpose: install
```

In PackageMaze, non-publish GitHub Actions CI access rules (`install`, `test`,
and `docker-build`) can set repository to `*` so every repository in your linked
GitHub organization that is shared with the PackageMaze GitHub App works
automatically without adding a rule per repository; unshared and outside-org
repositories are still refused, and publish rules stay pinned to a specific
repository.

If your GitHub organization policy restricts third-party Actions, download the
pinned `maze` binary directly from
[`packagemaze/maze-cli` Releases](https://github.com/packagemaze/maze-cli/releases),
verify its SHA-256 against [`maze-checksums.txt`](maze-checksums.txt), and run
`maze auth exchange-oidc` (or `maze auth exec --feed <org>/<feed> --purpose install -- <command>`)
directly in your job step.

Outside `purpose: docker-build`, setup-maze does not configure package clients.
Keep `.npmrc`, npm/pnpm/yarn/bun settings, pip/uv/Poetry index settings, and
any workflow environment for package clients in your project workflow or
repository configuration.

## Inputs

| Name               | Default                   | Description                                                                                                                                                                                          |
| ------------------ | ------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `version`          | `v0.0.27`                 | PackageMaze CLI release tag to install.                                                                                                                                                              |
| `sha256`           | pinned for `version`      | SHA-256 of the maze archive for this runner. Needed only for a release `maze-checksums.txt` does not list.                                                                                           |
| `repository`       | `packagemaze/maze-cli`    | GitHub repository that publishes maze CLI release assets.                                                                                                                                            |
| `install-dir`      | runner temp directory     | Directory where the maze binary is installed.                                                                                                                                                        |
| `release-base-url` | release URL for `version` | Override release asset base URL for tests and mirrors.                                                                                                                                               |
| `feed`             | unset                     | PackageMaze Feed in `org/feed` form. When omitted (and `feeds` is omitted), setup-maze only installs `maze`.                                                                                         |
| `feeds`            | unset                     | Multiple PackageMaze Feeds in `org/feed` form (newline- or comma-separated, up to 20) for one non-publish, non-docker-build Token. Cannot be combined with `feed`.                                   |
| `purpose`          | `install`                 | Token purpose passed to `maze auth exchange-oidc`.                                                                                                                                                   |
| `package`          | unset                     | No longer needed: a publish token is for its Feed. A name given here is passed on and ignored.                                                                                                       |
| `secret-id`        | protocol default          | Optional Docker BuildKit bundle id for `purpose: docker-build`. Use a lowercase protocol-matched id only when one Docker build needs multiple same-protocol Feeds; do not include a `token` segment. |

## Outputs

| Name            | Description                                                                                                                               |
| --------------- | ----------------------------------------------------------------------------------------------------------------------------------------- |
| `binary`        | Installed maze binary path.                                                                                                               |
| `path`          | Directory added to `PATH`.                                                                                                                |
| `token`         | PackageMaze token for non-Docker package-client steps when `feed` or `feeds` is set. The CLI writes the GitHub output and masks the token. |
| `build_number`  | Organization-scoped PackageMaze Build number returned by token exchange when supported.                                                   |
| `build_url`     | Canonical PackageMaze Build report URL returned by token exchange when supported.                                                         |
| `secret_files`  | `docker/build-push-action` `secret-files` value for `purpose: docker-build`.                                                              |
| `secret_args`   | `docker buildx build --secret` arguments for `purpose: docker-build`.                                                                     |
| `secret_id`     | BuildKit secret id to mount in Dockerfile for `purpose: docker-build`.                                                                    |
| `secret_path`   | Runner-temp secret bundle path for cleanup after the Docker build.                                                                        |

Use `secret_args` directly in the `run:` command, for example
`docker buildx build ${{ steps.maze-docker.outputs.secret_args }} .`. Do not
copy it into an environment variable first; shell quoting inside a variable is
not re-parsed.

setup-maze checks the downloaded archive against the SHA-256 it pins for that
release in [`maze-checksums.txt`](maze-checksums.txt), not against a checksum
file downloaded from the same release, which could be replaced along with the
archive. A release it does not list needs the `sha256` input. Name a release
rather than `latest`, which no pinned hash can cover.

setup-maze installs the Linux x64, Linux ARM64, macOS ARM64, and Windows x64
builds. On Windows runners the installed binary is `maze.exe`; `maze` on `PATH`
resolves to it from both PowerShell and bash steps.

Every token exchange carries one opaque `setup-maze_<random128>` setup
invocation id generated for that action invocation. PackageMaze can use this
caller-provided correlation value to connect the exchange and Token created by
the same setup call. The id contains no user intent and is not provider-signed
Build OIDC Evidence.
