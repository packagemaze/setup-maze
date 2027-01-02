# setup-maze

[PackageMaze](https://www.packagemaze.com/) is a private package registry for
npm, PyPI, Hex, NuGet, and Maven. It hosts the packages you publish, serves
public packages under the rules you set, and keeps a record of every version it
delivers.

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

For Docker image builds, request a normal `install` token with `token-file: true`
and pass `outputs.token_file` to BuildKit `--secret` (or `docker/build-push-action`
`secret-files`). Your Dockerfile and repository own package-client configuration
(such as `.npmrc`, `pip.conf`, `nuget.config`, or `settings.xml`):

```yaml
permissions:
  contents: read
  id-token: write

steps:
  - uses: actions/checkout@v6

  - id: maze
    uses: packagemaze/setup-maze@v0.0.20
    with:
      feed: <organization>/<feed>
      purpose: install
      token-file: true

  - uses: docker/build-push-action@v7
    with:
      context: .
      file: Dockerfile
      secret-files: |
        maze_token=${{ steps.maze.outputs.token_file }}

  - if: always()
    run: rm -f "$PACKAGE_MAZE_TOKEN_FILE"
    env:
      PACKAGE_MAZE_TOKEN_FILE: ${{ steps.maze.outputs.token_file }}
```

```dockerfile
# syntax=docker/dockerfile:1.7
RUN --mount=type=secret,id=maze_token \
    MAZE_TOKEN="$(cat /run/secrets/maze_token)" npm ci
```

If one Docker build installs from multiple Feeds of one Organization, pass
`feeds:` (newline- or comma-separated) with `token-file: true` to mint a single
token covering all of them.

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

In PackageMaze, non-publish GitHub Actions CI access rules (`install` and
`test`) can set repository to `*` so every repository in your linked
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

setup-maze does not configure package clients. Keep `.npmrc`, npm/pnpm/yarn/bun
settings, pip/uv/Poetry index settings, NuGet/Maven/Gradle/Hex configuration,
and any workflow environment for package clients in your project workflow or
repository configuration.

## Inputs

| Name               | Default                   | Description                                                                                                                                                       |
| ------------------ | ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `version`          | `v0.0.27`                 | PackageMaze CLI release tag to install.                                                                                                                           |
| `sha256`           | pinned for `version`      | SHA-256 of the maze archive for this runner. Needed only for a release `maze-checksums.txt` does not list.                                                        |
| `repository`       | `packagemaze/maze-cli`    | GitHub repository that publishes maze CLI release assets.                                                                                                         |
| `install-dir`      | runner temp directory     | Directory where the maze binary is installed.                                                                                                                     |
| `release-base-url` | release URL for `version` | Override release asset base URL for tests and mirrors.                                                                                                            |
| `feed`             | unset                     | PackageMaze Feed in `org/feed` form. When omitted (and `feeds` is omitted), setup-maze only installs `maze`.                                                      |
| `feeds`            | unset                     | Multiple PackageMaze Feeds in `org/feed` form (newline- or comma-separated, up to 20) for one non-publish Token. Cannot be combined with `feed`.                  |
| `purpose`          | `install`                 | Token purpose passed to `maze auth exchange-oidc` (`install`, `publish`, or `test`).                                                                              |
| `package`          | unset                     | No longer needed: a publish token is for its Feed. A name given here is passed on and ignored.                                                                    |
| `token-file`       | `"false"`                 | When `"true"`, writes the exchanged token to a mode-`0600` file in `RUNNER_TEMP` and exposes its path as `outputs.token_file` (useful for Docker BuildKit mounts). |

## Outputs

| Name           | Description                                                                                                                                      |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------ |
| `binary`       | Installed maze binary path.                                                                                                                      |
| `path`         | Directory added to `PATH`.                                                                                                                       |
| `token`        | PackageMaze token when `feed` or `feeds` is set. The CLI writes the GitHub output and masks the token.                                           |
| `token_file`   | Mode-`0600` runner-temp file path holding the raw token when `token-file` is `"true"`. Delete after use in an `if: always()` step when desired.  |
| `build_number` | Organization-scoped PackageMaze Build number returned by token exchange when supported.                                                          |
| `build_url`    | Canonical PackageMaze Build report URL returned by token exchange when supported.                                                                |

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
