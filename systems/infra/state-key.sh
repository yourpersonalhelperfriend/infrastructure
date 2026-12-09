# state-key <sops file>
#
# OpenTofu keeps its state in an R2 bucket. The state holds real secrets: each tunnel's secret,
# the deploy key and the Access service token. So tofu encrypts the state (and saved plans) before
# uploading them, and it needs a key for that.
#
# tofu doesn't keep the key itself. It runs a program and reads the key from its output, and this
# script is that program (config.nix names it). It decrypts `state_key` from the sops file and
# prints it in the format tofu expects:
# https://opentofu.org/docs/language/state/encryption/#external
#
# You don't run this by hand. It only matters if you rotate the state key.

# tofu first wants a header saying which protocol this speaks
echo '{"magic":"OpenTofu-External-Key-Provider","version":1}'
# then it sends what it stored about the key last time. there's only one key, so that isn't needed
cat >/dev/null
key=$(sops -d --extract '["state_key"]' "$1")
# the same key both ways, since it never changes
jq -cn --arg k "$key" '{keys: {encryption_key: $k, decryption_key: $k}, meta: {}}'
