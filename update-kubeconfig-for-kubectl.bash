#!/usr/bin/env bash
set -euo pipefail

# ---------------------------------------------------------------------------
# update-kubeconfig-for-kubectl.bash — Let kubectl on your local machine reach
# the NIPA GPU cluster with your notebook's permissions
# ---------------------------------------------------------------------------

usage() {
    cat <<EOF
Usage: $0 <ssh-host>

  <ssh-host>  The notebook's Host name in your ~/.ssh/config (for example, nipagpu-km-kim-ssh)
  -h, --help  Show this help message

Reads the cluster's address, its CA certificate, your namespace and the
notebook's ServiceAccount token over SSH. Then adds or refreshes a cluster,
user and context named after <ssh-host> (dots become -) in your kubeconfig
and switches to that context; other contexts stay as they are. Saves the
token, readable only by you, in ~/.kube/<context>.token.
EOF
    exit 1
}

[[ $# -eq 1 && "${1}" != -* ]] || usage
SSH_HOST="${1}"
command -v kubectl >/dev/null || { echo "ERROR: this machine has no kubectl; install it: https://kubernetes.io/docs/tasks/tools/" >&2; exit 1; }

# Startup files on the notebook may print before the values.
POD_VALUES=$(ssh "${SSH_HOST}" bash -s <<'REMOTE' | tail -n 4
SERVICEACCOUNT_DIR=/var/run/secrets/kubernetes.io/serviceaccount
# The in-cluster API server's certificate also lists the cluster's public hostname.
printf '%s\n' "$(echo | openssl s_client -connect kubernetes.default.svc:443 2>/dev/null |
    openssl x509 -noout -ext subjectAltName |
    grep -oE '[^ ,:]+-public\.[^ ,]+' | head -n 1)"
cat "${SERVICEACCOUNT_DIR}/namespace"; echo
base64 -w0 "${SERVICEACCOUNT_DIR}/ca.crt"; echo
cat "${SERVICEACCOUNT_DIR}/token"; echo
REMOTE
)
{ read -r PUBLIC_API_HOST; read -r NAMESPACE; read -r CA_BASE64; read -r TOKEN; } <<<"${POD_VALUES}" || true
[[ -n "${PUBLIC_API_HOST}" ]] || { echo "ERROR: could not read the cluster's public address from ${SSH_HOST}" >&2; exit 1; }
[[ -n "${NAMESPACE}" && -n "${CA_BASE64}" && -n "${TOKEN}" ]] || { echo "ERROR: could not read the ServiceAccount files from ${SSH_HOST}" >&2; exit 1; }

# kubectl config set splits property names on dots.
ENTRY_NAME="${SSH_HOST//./-}"
TOKEN_FILE="${HOME}/.kube/${ENTRY_NAME}.token"

mkdir -p "${HOME}/.kube"
install -m 600 /dev/null "${TOKEN_FILE}"
# The Python kubernetes client fails on a token file with a trailing newline.
printf '%s' "${TOKEN}" >"${TOKEN_FILE}"

kubectl config set-cluster "${ENTRY_NAME}" --server="https://${PUBLIC_API_HOST}" >/dev/null
kubectl config set "clusters.${ENTRY_NAME}.certificate-authority-data" "${CA_BASE64}" >/dev/null
# Keep the token out of command-line arguments, where ps shows it.
kubectl config set "users.${ENTRY_NAME}.tokenFile" "${TOKEN_FILE}" >/dev/null
kubectl config set-context "${ENTRY_NAME}" --cluster="${ENTRY_NAME}" --user="${ENTRY_NAME}" --namespace="${NAMESPACE}" >/dev/null
kubectl config use-context "${ENTRY_NAME}" >/dev/null

echo "kubectl now uses context ${ENTRY_NAME} (namespace ${NAMESPACE})."
kubectl auth whoami
