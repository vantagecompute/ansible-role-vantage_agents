# Recipes for the vantage_agents role. Run `just` to list them.

default:
    @just --list

# Lint the role. ansible-lint lists every plugin through ansible-doc, and
# ansible-core 2.22 answers with deprecation warnings for its own oneline and
# tree callbacks. They say nothing about this role, so they are silenced here;
# ansible-lint's own deprecation rules still run.
lint:
    ANSIBLE_DEPRECATION_WARNINGS=False uvx ansible-lint

# Check the playbooks parse.
syntax:
    ansible-playbook --syntax-check -i localhost, tests/converge.yml

# Run the role twice against a throwaway Ubuntu 26.04 host and check that the
# second run changes nothing. The host must be disposable: the test installs
# stub services and a stub artifact server. It proves the role's Ansible logic
# only; real verification needs a host from the Vantage image and a real
# cluster. Usage: just test <inventory>, where <inventory> is an inventory
# file or a host followed by a comma, such as "ubuntu@10.0.0.5,".
test inventory:
    ansible-playbook -i {{inventory}} tests/prepare.yml
    ansible-playbook -i {{inventory}} tests/converge.yml
    ansible-playbook -i {{inventory}} tests/converge.yml | tee "${TMPDIR:-/tmp}/vantage-agents-second-run.log"
    grep -E 'changed=0 .*failed=0' "${TMPDIR:-/tmp}/vantage-agents-second-run.log"
    ansible-playbook -i {{inventory}} tests/verify.yml
    # A key rotated while nothing is watching is picked up at the next boot.
    ansible-playbook -i {{inventory}} tests/verify_boot_sync.yml
    # An https slurmrestd with a private authority: both agents are told where
    # the bundle is, and each can read it as its service user.
    ansible-playbook -i {{inventory}} tests/converge.yml -e vantage_agents_slurmrestd_url=https://127.0.0.1:6820 -e vantage_agents_slurmrestd_tls_ca_file=/etc/slurm/tls-ca.crt
    ansible-playbook -i {{inventory}} tests/verify_tls_ca.yml
    ansible-playbook -i {{inventory}} tests/converge.yml
    # An upgrade that keeps a vref-agent build which only reads a minted token
    # must be refused, by the role's own check and for that reason, and leave
    # the host as it was. Any other failure is a failure of this test.
    ansible-playbook -i {{inventory}} tests/stage_old_build.yml
    ! ansible-playbook -i {{inventory}} tests/converge.yml -e vantage_agents_vref_agent_version=0.1.4-tokenfile > "${TMPDIR:-/tmp}/vantage-agents-old-build.log" 2>&1
    grep -q 'The vref-agent build 0.1.4-tokenfile .* does not read VREF_AGENT_SLURM_TOKEN_KEY_FILE' "${TMPDIR:-/tmp}/vantage-agents-old-build.log"
    grep -q 'vref-agent was left as it was' "${TMPDIR:-/tmp}/vantage-agents-old-build.log"
    ansible-playbook -i {{inventory}} tests/verify_old_build.yml

# Install the documentation site's dependencies.
docs-install:
    cd docusaurus && yarn install

# Start the documentation site locally, reloading as you edit.
docs-dev: docs-install
    cd docusaurus && yarn start

# Build the documentation site. A broken link fails the build.
docs-build: docs-install
    cd docusaurus && yarn build

# Build the documentation site and serve the result.
docs-serve: docs-build
    cd docusaurus && yarn serve

# Remove the documentation site's build output.
docs-clean:
    cd docusaurus && rm -rf build .docusaurus

# Usage: just release 0.1.0. CI then publishes that version to Ansible Galaxy
# as vantagecompute.vantage_agents and deploys the documentation site.
# Tag a release from main and push the tag.
release version:
    #!/usr/bin/env bash
    set -euo pipefail
    VERSION="{{version}}"

    # The same pattern the Release and Deploy docs workflows trigger on. A tag
    # that does not match would be pushed and then ignored by both.
    if [[ ! "${VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "Version '${VERSION}' is not valid. Use three numbers such as 1.2.3, with no leading v." >&2
        exit 1
    fi

    if [ "$(git rev-parse --abbrev-ref HEAD)" != "main" ]; then
        echo "Releases are tagged from main. Switch to main first." >&2
        exit 1
    fi

    if ! git diff --quiet || ! git diff --cached --quiet; then
        echo "Working tree is not clean. Commit or stash changes before releasing." >&2
        exit 1
    fi

    git fetch --quiet --tags origin main
    if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
        echo "main differs from origin/main. Pull or push first, so the tag names a commit that is on GitHub." >&2
        exit 1
    fi

    if git rev-parse --verify --quiet "refs/tags/${VERSION}" >/dev/null; then
        echo "Tag ${VERSION} already exists." >&2
        exit 1
    fi

    echo "Linting the role before tagging..."
    just lint

    git tag -a "${VERSION}" -m "Release ${VERSION}"
    git push origin "${VERSION}"
    echo "Released ${VERSION} -- CI will publish it to Ansible Galaxy and deploy the docs."
