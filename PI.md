# Claudio Pi candidate

On the claudio-pi branch, Containerfile builds the headless Pi runtime, not
Claude Code. The legacy CLI, plugins and integration examples do not apply.
Use a trusted skills revision: installers run at build time.

```sh
make oci-build IMAGE_NAME=localhost/claudio-pi:dev
make smoke-test IMAGE_NAME=localhost/claudio-pi:dev
```

Make resolves the pinned release to a commit. Set CS_REF_TYPE=branch and
CS_REF=main, or CS_REF_TYPE=pr and CS_REF=<number>, for local testing.
For a direct Podman build, pass --build-arg SKILLS_REV=<full-commit>.
Mapt and Pulumi require --build-arg INSTALL_MAPT=true; set INSTALL_MAPT=true
when testing that variant. Branch CI publishes only candidate tags of the
form pi-<commit> and pi-<commit>-<arch>. Use the manifest digest for consumers.

## Run

The default is Models.corp cb-inkling-2-small with high effort, 16384
thinking tokens and 32768 total completion tokens. Provide a readable
/run/secrets/claudio-models-corp at runtime and trusted TLS roots as needed.
For a different provider, mount your own Pi models.json into
/sandbox/.pi/agent/models.json and supply its runtime credentials:

```sh
podman run --rm -v "$PWD/models.json:/sandbox/.pi/agent/models.json:ro,Z" \
  -e MY_PROVIDER_KEY localhost/claudio-pi:dev \
  --provider my-provider --model my-model --thinking medium "Your task"
```

Use a disposable writable workspace, scoped credentials and external isolation.
The image alone does not enforce OpenShell policy. For arbitrary UIDs, use
group 0 and set XDG_CONFIG_HOME to a directory owned by the UID for Podman.
The runtime passes Pi JSON events through stdout; treat logs as sensitive.
Missing completion, provider errors, aborts and truncation fail the process.
Independently verify the requested effect before declaring job success.
