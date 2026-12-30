#!/bin/sh
# Sends dist/fanficly-extension-<version>.zip to the Chrome Web Store (API v2)
# from GitHub Actions, with no stored key: GitHub's OIDC token is exchanged
# through Google's Workload Identity Federation for a ten-minute token of the
# service account linked to the publisher. Only the release workflow runs it.
#
#   CWS_PUBLISHER_ID, CWS_EXTENSION_ID           the dashboard's publisher and item IDs
#   GCP_WORKLOAD_IDENTITY_PROVIDER               projects/<number>/locations/global/workloadIdentityPools/<pool>/providers/<provider>
#   GCP_SERVICE_ACCOUNT                          the service account's email
#   PUBLISH=true                                 also submit the upload for review (it goes live once approved)
#
# Uploads and publishes are never retried: a second POST could send a second version.
set -eu
cd "$(dirname "$0")/.."
: "${CWS_PUBLISHER_ID:?}" "${CWS_EXTENSION_ID:?}" "${GCP_WORKLOAD_IDENTITY_PROVIDER:?}" "${GCP_SERVICE_ACCOUNT:?}"
: "${ACTIONS_ID_TOKEN_REQUEST_URL:?needs permissions: id-token: write}" "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:?}"

version=$(node -p "require('./manifest.json').version")
zip="dist/fanficly-extension-$version.zip"
[ -f "$zip" ] || { echo "::error::$zip is missing; run npm run build"; exit 1; }

audience="//iam.googleapis.com/$GCP_WORKLOAD_IDENTITY_PROVIDER"
oidc=$(curl -fsS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=$(node -p 'encodeURIComponent(process.argv[1])' "$audience")" | jq -r .value)
need() { [ -n "$2" ] && [ "$2" != null ] || { echo "::error::No $1 (check the workload identity provider and service account)"; exit 1; }; }
need "GitHub OIDC token" "$oidc"
echo "::add-mask::$oidc"
federated=$(jq -n --arg a "$audience" --arg t "$oidc" '{
  grant_type: "urn:ietf:params:oauth:grant-type:token-exchange", audience: $a,
  scope: "https://www.googleapis.com/auth/cloud-platform",
  requested_token_type: "urn:ietf:params:oauth:token-type:access_token",
  subject_token_type: "urn:ietf:params:oauth:token-type:jwt", subject_token: $t}' |
  curl -fsS -H 'Content-Type: application/json' -d @- https://sts.googleapis.com/v1/token | jq -r .access_token)
need "federated token" "$federated"
echo "::add-mask::$federated"
token=$(curl -fsS -H "Authorization: Bearer $federated" -H 'Content-Type: application/json' \
  -d '{"scope":["https://www.googleapis.com/auth/chromewebstore"],"lifetime":"600s"}' \
  "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/$GCP_SERVICE_ACCOUNT:generateAccessToken" | jq -r .accessToken)
need "Chrome Web Store token" "$token"
echo "::add-mask::$token"

item="publishers/$CWS_PUBLISHER_ID/items/$CWS_EXTENSION_ID"
api=https://chromewebstore.googleapis.com
echo "Uploading $zip ($version)"
state=$(curl -sS -H "Authorization: Bearer $token" -H 'Content-Type: application/zip' -X POST \
  --data-binary "@$zip" "$api/upload/v2/$item:upload" | tee /dev/stderr | jq -r '.uploadState // "FAILED"')
tries=0
while [ "$state" = IN_PROGRESS ] && [ $tries -lt 30 ]; do
  sleep 10
  tries=$((tries + 1))
  state=$(curl -fsS -H "Authorization: Bearer $token" "$api/v2/$item:fetchStatus" | jq -r '.lastAsyncUploadState // "FAILED"')
done
[ "$state" = SUCCEEDED ] || { echo "::error::Chrome Web Store upload ended $state (a version must be higher than the last upload)"; exit 1; }
echo "Uploaded $version"

if [ "${PUBLISH:-false}" = true ]; then
  curl -sS -H "Authorization: Bearer $token" -H 'Content-Type: application/json' -X POST \
    -d '{"publishType":"DEFAULT_PUBLISH"}' "$api/v2/$item:publish" | tee /dev/stderr |
    jq -e '.state == "PENDING_REVIEW" or .state == "PUBLISHED" or .state == "STAGED"' >/dev/null ||
    { echo "::error::Chrome Web Store did not take the submission"; exit 1; }
  echo "Submitted $version for review"
else
  echo "Not submitted: the upload waits as a draft in the dashboard"
fi
