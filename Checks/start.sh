# start.sh <log> <arguments for the app>...   Starts the app anew and waits until it runs, which can take a minute.
log="$1"; shift
last() { grep "app started" "$log" | tail -1; }
before=$(last)
xcrun simctl launch --terminate-running-process "$device" app.windrop.ios "$@"
for i in $(seq 90); do
  now=$(last)
  [ -n "$now" ] && [ "$now" != "$before" ] && { sleep 5; exit 0; }
  sleep 1
done
echo "::error::The app did not start within 90 seconds"
exit 1
