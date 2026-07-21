#!/bin/zsh
set -euo pipefail

cd "${0:A:h}/.."

echo "Installing Xcode 26.3. Enter your Apple ID, two-factor code, and Mac administrator password only in this Terminal window when prompted."
xcodes install 26.3 --select --update --experimental-unxip

echo "Completing Xcode's first-launch setup."
sudo xcodebuild -runFirstLaunch

echo "Downloading the current iOS Simulator runtime."
xcodebuild -downloadPlatform iOS

echo "Xcode setup finished. You can close this Terminal window."
