# On-demand model delivery (v1)

Status: implementation baseline; public artifact publication and signed-device QA are open.

ColorCamera and MetronomePro/26 share the `CoreAIModelDelivery` resource
provider, `CoreAIModelSettingsStore` download state and `CoreAIModelDownloadControls`.
Apple and cloud providers need no model download. An existing bundled export
remains a supported developer fallback. No automatic download, no runtime
executable code download, no model files in Git.

The user explicitly downloads the model in Settings. A fixed HTTPS release
manifest identifies the artifact and lists relative file paths, asset names,
lengths and SHA-256 hashes. The client validates the manifest, downloads assets
to temporary files, verifies byte counts and hashes, and atomically moves the
completed resource directory into Application Support (excluded from backup).
Interrupted downloads discard staging data and can be retried. Progress is
verified bytes, not live network bytes. The resource provider rechecks its
installed directory on each availability request. Model preparation remains
separate and user/first-use driven. No installed model replacement or removal
is performed in v1 because active inference must not race resource deletion.
Background/resumable transfer and signed manifests are follow-up work.
HTTPS trust is the configured release publisher; the hashes detect corruption,
not a compromise of that publisher. No untrusted manifest URL is user-editable.

## Publish the actual artifact (developer Mac, not CI)

Review the source model/export redistribution terms and include applicable
license notices before public publication. The intended tag and asset layout
are fixed in the app contract; do not republish different bytes under the tag.

```sh
sh Scripts/provision-coreai-model.sh --destination /tmp/qwen3-ios-model --output-name qwen3-ios-model
python3 Scripts/build-model-release.py --source /tmp/qwen3-ios-model --output /tmp/qwen3-ios-release
gh release create qwen3-0.6b-ios-v1 --repo rushairer/AICoreKit --draft --title "Qwen3-0.6B iOS model v1" --notes "Core AI model data; review license notices."
gh release upload qwen3-0.6b-ios-v1 /tmp/qwen3-ios-release/model-[0-9]* --repo rushairer/AICoreKit
gh release upload qwen3-0.6b-ios-v1 /tmp/qwen3-ios-release/model-manifest.json --repo rushairer/AICoreKit
# Add the required model license notices to the release, then publish.
gh release edit qwen3-0.6b-ios-v1 --repo rushairer/AICoreKit --draft=false
```

The final expected manifest URL is
`https://github.com/rushairer/AICoreKit/releases/download/qwen3-0.6b-ios-v1/model-manifest.json`.
Until the release is public, a 404 is a visible "not available yet" state, not
success. Confirm every asset is downloadable and validate a signed iOS 27
device: no-model install, cancel/retry, corrupt asset rejection, successful
download, first preparation, warm restart, real inference, Apple/cloud routing,
iOS 26 fallback and app distribution review. Do not report readiness before
these gates pass. If an individual asset exceeds GitHub's size limit, a
different approved artifact host or chunked format is required.
