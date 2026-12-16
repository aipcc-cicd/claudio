# claudio

> **claudio-pi branch:** See [PI.md](PI.md) for the headless Pi build and runtime.
> The instructions below describe the legacy Claude Code image.

OCI image to make claude code portable; the model is being setup to use through Google Vertex AI API.

Additional functionality is provided through the [productization-skills marketplace](https://github.com/opendatahub-io/productization-skills).

# Build

To build the container run the command:

```bash
make oci-build
```

This builds for the native architecture of the current platform.

You can customize the image name and tag:

```bash
IMAGE_REPO=ghcr.io/myorg/claudio IMAGE_TAG=latest make oci-build
```

By default, the Makefile uses Podman. To use Docker instead:

```bash
CONTAINER_MANAGER=docker make oci-build
```

Available targets:
- `oci-build` - Build container image for native architecture
- `oci-rebuild` - Remove existing image and rebuild from scratch (no cache)
- `oci-push` - Push container image
- `oci-tag` - Tag existing image with new tag
- `oci-manifest-build` - Create multi-arch manifest from arch-tagged images
- `oci-manifest-push` - Push manifest to registry

## Productization Skills Reference

For PR builds (`CS_REF_TYPE=pr`), the image build clones [productization-skills](https://github.com/opendatahub-io/productization-skills) into `/home/claudio/productization-skills/`. For branch and tag builds, it adds the remote marketplace at the selected `CS_REF`. Both paths then:

1. **Fetches the specified git ref** — a branch, tag, or pull request head
2. **Runs tool installers** — iterates over `productization-plugin/tools/*/install.sh` and executes each one (e.g. jq, kubectl)
3. **Installs Python dependencies** — installs packages from `productization-plugin/tools/python/*-requirements.txt`
4. **Generates plugin configs** — registers skills and tools so Claude can discover them at runtime

The git ref is controlled by two build args:
- `CS_REF_TYPE` — one of `branch`, `tag`, or `pr` (default: `branch`)
- `CS_REF` — the branch name, tag name, or PR number (default: `main`)

```bash
# From a branch (default)
CS_REF_TYPE=branch CS_REF=main make oci-build

# From a tag
CS_REF_TYPE=tag CS_REF=v0.1.0 make oci-build

# From a pull request
CS_REF_TYPE=pr CS_REF=9 make oci-build
```

### Testing productization-skills changes in downstream images

When developing changes to productization-skills that affect a downstream image (e.g. aipcc-claudio), you can test end-to-end before merging:

1. Open a PR in productization-skills (e.g. PR #9)
2. Build the claudio base image referencing that PR:
   ```bash
   CS_REF_TYPE=pr CS_REF=9 make oci-build
   ```
   This produces a local image tagged `quay.io/aipcc-cicd/claudio:dev`.
3. In the downstream repo, point the `FROM` line at that local image (or tag it to match the expected base tag) and build:
   ```bash
   # In aipcc-claudio
   make oci-build
   ```
4. Run the resulting container and verify the changes work as expected.

# Usage

The recommended way to run claudio locally is through a wrapper script. It handles volume mounts, user namespace mapping, and environment loading automatically.

## Wrapper Script Setup

Copy or symlink [`cli/claudio`](cli/claudio) to `~/.local/bin/claudio`:

```bash
cp cli/claudio ~/.local/bin/claudio
chmod +x ~/.local/bin/claudio
```

The gcloud mount shares your host's Google Cloud credentials with the container. This is required because claudio uses Google Vertex AI as its default Claude API provider — `ANTHROPIC_VERTEX_PROJECT_ID` and `ANTHROPIC_VERTEX_PROJECT_QUOTA` identify the GCP project, while the gcloud credentials handle authentication. Make sure you're logged in on the host first (`gcloud auth application-default login`).

The kubeconfig mount expects a dedicated read-only kubeconfig at `~/.kube/claudio-reader.kubeconfig`. This keeps claudio's cluster access separate from your default kubeconfig.

The `.gitconfig`, `.ssh`, and SSH agent socket mounts are only needed if you want claudio to interact with git repositories over SSH or create SSH-signed commits. If you only work with HTTPS remotes and unsigned commits, these can be omitted.

Store your secrets in `~/.config/claudio/.env`:

```bash
GITLAB_TOKEN=...
ANTHROPIC_VERTEX_PROJECT_ID=...
ANTHROPIC_VERTEX_PROJECT_QUOTA=...
SLACK_XOXC_TOKEN=xoxc-...
SLACK_XOXD_TOKEN=xoxd-...
```

## Working with Local Projects

The wrapper script mounts `${PWD}` to `/home/claudio/workdir` automatically. Run `claudio` from the root of your project to work with local files:

```bash
cd ~/my-project
claudio
```

## One-time Prompt

```bash
claudio -p "do something for me Claudio"
```

## Git Integration

Git identity, commit signing, and remote authentication can be configured via environment variables. This is useful in CI pipelines and containerized environments where mounting `.gitconfig` is not practical.

| Variable | Description |
|---|---|
| `GIT_USER_NAME` | Sets `git config --global user.name` |
| `GIT_USER_EMAIL` | Sets `git config --global user.email` |
| `GIT_SSH_SIGNING_KEY` | Path to an SSH key for commit signing. Enables `gpg.format ssh` and `commit.gpgsign true` |
| `GITLAB_TOKEN` | GitLab personal access token, used by `glab` for API operations |
| `GITLAB_HOST` | GitLab instance URL, used by `glab` (defaults to `gitlab.com`) |

These are optional — if unset, git uses whatever config is already present (e.g. a mounted `.gitconfig`). This handles a single git identity. For multi-instance setups, configure per-host credentials in the configuration file (`~/.config/glab-cli/config.yml`).

## GitLab CI Integration

Claudio provides a reusable GitLab CI template for running claudio jobs in your pipelines. Include it in your project's `.gitlab-ci.yml`:

```yaml
include:
  - project: 'aipcc-cicd/claudio'
    file: 'integrations/gitlab-ci/claudio.yml'

my-claudio-job:
  extends: .claudio
  variables:
    CLAUDIO_PROMPT: "Analyze the latest MRs and report to Slack"
```

The `.claudio` template uses the claudio image directly as the job container. You just set `CLAUDIO_PROMPT` and claudio runs with the entrypoint handling gcloud auth and setup.

Available variables:
- `CLAUDIO_PROMPT` (required) — the prompt to run
- `CLAUDIO_IMAGE` — override the claudio image (default: `quay.io/aipcc-cicd/claudio:latest`)
- `CLAUDIO_EXTRA_ARGS` — extra arguments passed to claudio
- `CLAUDIO_STREAM` — set to `1` to enable human-readable streaming output in the job log
- `CLAUDIO_LOG_FILE` — write a plain-text log (no ANSI codes) to this path (streaming mode only)
- `CLAUDIO_WRAP` — word-wrap output at N columns, `0` to disable (streaming mode only)
- `NO_COLOR` — set to `1` to disable ANSI color codes in streaming output

### Streaming mode

When `CLAUDIO_STREAM=1`, the entrypoint automatically pipes Claude's output through a stream parser that renders tool calls, thinking, token stats, and errors as readable log lines. The raw `--output-format stream-json` flags are added automatically — you don't need to include them in `CLAUDIO_EXTRA_ARGS`.

```yaml
my-claudio-job:
  extends: .claudio
  variables:
    CLAUDIO_STREAM: "1"
    CLAUDIO_LOG_FILE: "claudio-stream.log"
    CLAUDIO_PROMPT: "Do something useful"
```

Downstream projects can extend this template to add their own secret management.

## Releasing

Releases are fully automated via GitHub Actions — no manual commits or version bumps needed.

1. Go to **Actions** → **Release** → **Run workflow**
2. Enter the version (e.g. `v0.8.0`) and the productization-skills tag to pin (e.g. `v0.5.5`)
3. Click **Run workflow**

The workflow builds multi-arch images, pushes to Quay (`quay.io/aipcc-cicd/claudio:v0.8.0`), creates a git tag, and publishes a GitHub Release with auto-generated notes.

### Patch releases

If you need to patch an older release:

1. Create a release branch from the tag: `git checkout -b release-0.7 v0.7.0`
2. Cherry-pick the fix(es) and push the branch: `git push origin release-0.7`
3. Run the release workflow, selecting the release branch as the target
