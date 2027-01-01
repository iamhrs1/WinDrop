# Fails with the reason if the app has crashed.
xcrun simctl spawn "$device" launchctl list | grep -q 'UIKitApplication:app.windrop.ios' && exit 0
sleep 5     # until the report is written
report=$(ls -t ~/Library/Logs/DiagnosticReports/WinDrop* 2>/dev/null | head -1)
echo "::error::The app is no longer running. $([ -n "$report" ] && grep -E '"(type|signal|symbol|sourceFile)"' "$report" | head -40 | tr -s ' \n' ' ' | cut -c1-3000)"
exit 1
