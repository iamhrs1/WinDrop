# start.sh <log> <arguments for the app>...   Starts the app anew and waits until it shows its screen, which can take a minute.
log="$1"; shift
last() { grep "on the screen" "$log" | tail -1; }
before=$(last)
xcrun simctl launch --terminate-running-process "$device" app.windrop.ios "$@"
for i in $(seq 120); do
  now=$(last)
  [ -n "$now" ] && [ "$now" != "$before" ] && { sleep 3; bash Checks/alive.sh; exit; }
  sleep 1
done
bash Checks/alive.sh
echo "::error::The app showed nothing within 120 seconds"
exit 1
