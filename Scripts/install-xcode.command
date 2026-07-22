#!/bin/zsh
set -euo pipefail

cd "${0:A:h}/.."

XCODE_APP="/Applications/Xcode-26.3.0.app"

if [[ ! -d "$XCODE_APP" ]]; then
    echo "Installing Xcode 26.3. Enter account details only in this Terminal window if Apple prompts for them."
    xcodes install 26.3 --no-aria2
fi

echo "Selecting Xcode 26.3 and completing first-launch setup. Enter your Mac administrator password only in this Terminal window."
sudo xcode-select --switch "$XCODE_APP/Contents/Developer"
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch

echo "Downloading the current iOS Simulator runtime."
xcodebuild -downloadPlatform iOS

echo "Xcode setup finished. You can close this Terminal window."
