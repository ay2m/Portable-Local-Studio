#!/bin/bash
# Xcode Cloud post-clone script (must stay executable: chmod +x ci_post_clone.sh).
# Runs automatically after Xcode Cloud clones the repository, before xcodebuild.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APPLE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUNDLED_MODELS_DIR="$APPLE_DIR/BundledModels"

echo "=== Xcode Cloud post-clone ==="
echo "Workflow : ${CI_WORKFLOW:-local}"
echo "Scheme   : ${CI_XCODE_SCHEME:-unknown}"
echo "Platform : ${CI_PRODUCT_PLATFORM:-unknown}"
echo "Build #  : ${CI_BUILD_NUMBER:-local}"
echo "Commit   : ${CI_COMMIT:-unknown}"

# Prevent SwiftPM plugin or macro trust prompts from blocking headless CI builds.
defaults write com.apple.dt.Xcode IDESkipPackagePluginFingerprintValidatation -bool YES
defaults write com.apple.dt.Xcode IDESkipMacroFingerprintValidation -bool YES

# Ensure BundledModels exists (referenced as a folder resource by LocalStudioiOS).
mkdir -p "$BUNDLED_MODELS_DIR"

is_coreml_model() {
    local d="$1"
    [[ ( -d "$d/TextEncoder.mlmodelc" || -d "$d/TextEncoder2.mlmodelc" ) && -d "$d/VAEDecoder.mlmodelc" && -f "$d/vocab.json" && -f "$d/merges.txt" ]] || return 1
    [[ -d "$d/Unet.mlmodelc" || ( -d "$d/UnetChunk1.mlmodelc" && -d "$d/UnetChunk2.mlmodelc" ) ]]
}

# Optional: set BUNDLED_MODEL_URL in Xcode Cloud workflow environment variables to a .zip
# containing a compiled CoreML Stable Diffusion model folder to ship inside LocalStudioiOS.
if [[ -n "${BUNDLED_MODEL_URL:-}" ]] && [[ "${CI_XCODE_SCHEME:-}" == "LocalStudioiOS" || "${CI_PRODUCT_PLATFORM:-}" == "iOS" ]]; then
    echo "Downloading CoreML model from BUNDLED_MODEL_URL..."
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT

    ZIP_PATH="$TMP_DIR/model.zip"
    EXTRACT_DIR="$TMP_DIR/extracted"
    mkdir -p "$EXTRACT_DIR"

    curl -fSL --retry 3 --retry-delay 5 "$BUNDLED_MODEL_URL" -o "$ZIP_PATH"
    ditto -xk "$ZIP_PATH" "$EXTRACT_DIR"

    MODEL_DIR=""
    if is_coreml_model "$EXTRACT_DIR"; then
        MODEL_DIR="$EXTRACT_DIR"
    else
        while IFS= read -r candidate; do
            if is_coreml_model "$candidate"; then
                MODEL_DIR="$candidate"
                break
            fi
        done < <(find "$EXTRACT_DIR" -mindepth 1 -maxdepth 2 -type d ! -name "__MACOSX")
    fi

    if [[ -z "$MODEL_DIR" ]]; then
        echo "ERROR: BUNDLED_MODEL_URL archive did not contain a valid CoreML Stable Diffusion model." >&2
        exit 1
    fi

    MODEL_NAME="${BUNDLED_MODEL_NAME:-$(basename "$MODEL_DIR")}"
    if [[ "$MODEL_DIR" == "$EXTRACT_DIR" && -z "${BUNDLED_MODEL_NAME:-}" ]]; then
        MODEL_NAME="bundled-model"
    fi

    echo "Bundling CoreML model '$MODEL_NAME' into BundledModels..."
    rsync -a --delete --exclude 'SafetyChecker.mlmodelc' --exclude '.DS_Store' \
        "$MODEL_DIR/" "$BUNDLED_MODELS_DIR/$MODEL_NAME/"
    echo "BundledModels size: $(du -sh "$BUNDLED_MODELS_DIR" | cut -f1)"
else
    echo "BUNDLED_MODEL_URL not set (or non-iOS build); building without pre-bundled CoreML model."
fi

echo "=== post-clone complete ==="
