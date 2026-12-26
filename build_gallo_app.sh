#!/bin/bash
# Builds this fork and makes a runnable copy of the installed OpenBCI GUI with the new code in it.
# The installed app in /Applications is only read, never changed. Output: dist/OpenBCI_GUI_Gallo.app
# Needs: Processing 4 in /Applications, the GUI's libraries copied to ~/Documents/Processing/libraries (see README), and OpenBCI_GUI.app v6.0.0-beta.1 installed.
set -e
cd "$(dirname "$0")"
P=/Applications/Processing.app/Contents/MacOS/Processing
SRC=/Applications/OpenBCI_GUI.app
B=$(mktemp -d)
"$P" cli --sketch="$PWD/OpenBCI_GUI" --output="$B/classes" --force --build 2>&1 | grep -v "sun.awt"
[ -f "$B/classes/OpenBCI_GUI.class" ] || { echo "Build failed"; exit 1; }
printf 'Manifest-Version: 1.0\nMain-Class: OpenBCI_GUI\n' > "$B/manifest.txt"
(cd "$B/classes" && jar cfm "$B/OpenBCI_GUI.jar" "$B/manifest.txt" *.class)
mkdir -p dist && rm -rf dist/OpenBCI_GUI_Gallo.app
cp -R "$SRC" dist/OpenBCI_GUI_Gallo.app
cp "$B/OpenBCI_GUI.jar" dist/OpenBCI_GUI_Gallo.app/Contents/Java/OpenBCI_GUI.jar
# its own identity, so it is never confused with the installed app
for k in CFBundleIdentifier CFBundleName CFBundleDisplayName; do /usr/libexec/PlistBuddy -c "Set :$k OpenBCI_GUI_Gallo" dist/OpenBCI_GUI_Gallo.app/Contents/Info.plist 2>/dev/null || true; done
xattr -cr dist/OpenBCI_GUI_Gallo.app 2>/dev/null || true
codesign --force --deep -s - dist/OpenBCI_GUI_Gallo.app 2>/dev/null || echo "Note: ad-hoc signing failed, the app may still run"
rm -rf "$B"
echo "Built dist/OpenBCI_GUI_Gallo.app"
