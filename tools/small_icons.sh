#!/bin/zsh
# Keeps the 11 app icons at a few KB instead of 5 MB each. Xcode runs this after every iPhone build, before signing.
# If something doesn't fit, for example after an Xcode update, the app keeps Xcode's icons: bigger, but fine.
# Usage: small_icons.sh <Assets.car> <folder for temporary files> <iphoneos or iphonesimulator>
car=$1 work=$2/small-icons here=${0:a:h}
rm -rf $work && mkdir -p $work || exit 0
names=() ; for set in $here/OlderIcons.xcassets/Icon*.appiconset; do names+=(--alternate-app-icon ${set:t:r}); done
stay() { echo "warning: The app icons stay big ($1). See tools/small_icons.sh"; exit 0; }
# Without Xcode's own settings, which are for the iPhone.
env -i PATH=/usr/bin:/bin HOME=$HOME ${DEVELOPER_DIR:+DEVELOPER_DIR=$DEVELOPER_DIR} xcrun --sdk macosx clang -fobjc-arc -framework Foundation $here/small_icons.m -o $work/swap >$work/log 2>&1 || stay "the tool didn't build"
xcrun actool --platform $3 --minimum-deployment-target 17.0 --target-device iphone --app-icon AppIcon $names --compile $work --output-partial-info-plist $work/i.plist $here/OlderIcons.xcassets >>$work/log 2>&1
[[ -f $work/Assets.car ]] || stay "the flat icons didn't build"
cp $car $work/App.car && $work/swap $work/App.car $work/Assets.car || stay "swapping stopped with $?"
# Everything but the swapped pictures has to be exactly as before.
rest() { xcrun assetutil --info $1 | grep -cE '"AssetType" : "(IconImageStack|IconGroup|Vector|Color|Icon Image|Image|MultiSized Image)"' }
[[ $(rest $work/App.car) == $(rest $car) ]] || stay "something else changed"
cp $work/App.car $car
