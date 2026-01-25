#!/usr/bin/env bash
set -euo pipefail

# Change to script directory to ensure relative paths work
cd "$(dirname "$0")"

VARS_DIR="ansible/inventory/group_vars"
PLAYBOOK="ansible/playbooks/site.yml"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options] <environment> [ansible-playbook options...]

Deploy the incus-rack lab environment with local configuration overrides.
Runs ansible-lint before deployment by default.

Options:
  --lint-only    Run ansible-lint only, without deploying
  -h, --help     Show this help message

Arguments:
  environment    Environment name (e.g., dev, staging, prod)
                 Requires ${VARS_DIR}/all.local.yml
                 and ${VARS_DIR}/env-<environment>.local.yml to exist

Examples:
  $(basename "$0") dev
  $(basename "$0") --lint-only dev
  $(basename "$0") dev --check
  $(basename "$0") staging --tags containers
  $(basename "$0") prod --limit labhost -v
EOF
    exit 1
}

# Show help if no arguments
if [[ $# -eq 0 ]]; then
    usage
fi

# Parse options
LINT_ONLY=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --lint-only)
            LINT_ONLY=true
            shift
            ;;
        -h|--help)
            usage
            ;;
        -*)
            # Stop parsing our options, rest goes to ansible
            break
            ;;
        *)
            # First non-option is environment
            break
            ;;
    esac
done

if [[ $# -eq 0 ]]; then
    echo "Error: environment argument required" >&2
    usage
fi

ENV="$1"
shift

# Check required files exist
ALL_LOCAL="${VARS_DIR}/all.local.yml"
ENV_LOCAL="${VARS_DIR}/env-${ENV}.local.yml"

missing=()
[[ -f "$ALL_LOCAL" ]] || missing+=("$ALL_LOCAL")
[[ -f "$ENV_LOCAL" ]] || missing+=("$ENV_LOCAL")

if [[ ${#missing[@]} -gt 0 ]]; then
    echo "Error: Missing required configuration files:" >&2
    for f in "${missing[@]}"; do
        echo "  - $f" >&2
    done
    exit 1
fi

# Run ansible-lint if requested
run_lint() {
    echo "Running ansible-lint with local overrides..."
    ansible-lint "$PLAYBOOK" \
        --extra-vars "@${ALL_LOCAL}" \
        --extra-vars "@${ENV_LOCAL}"
}

if [[ "$LINT_ONLY" == true ]]; then
    run_lint
    exit $?
fi

# Always lint before deploying
run_lint || exit $?
echo ""
echo "Lint passed. Proceeding with deployment..."
echo ""

# Run ansible-playbook with overrides (later files take precedence)
exec ansible-playbook "$PLAYBOOK" \
    -e "@${ALL_LOCAL}" \
    -e "@${ENV_LOCAL}" \
    "$@"
