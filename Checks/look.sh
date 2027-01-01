# look.sh <name> <screen> [light|dark] [size of the text]   Puts a picture of one screen into the notes.
log="$data/Library/Application Support/log.txt"
xcrun simctl ui "$device" appearance "${3:-light}"
xcrun simctl ui "$device" content_size "${4:-large}"
bash Checks/start.sh "$log" -look "$2" || exit 1
for i in $(seq 60); do tail -5 "$log" | sed -n '/on the screen/,$p' | grep -q "shows $2" && break; sleep 1; done
tail -5 "$log" | sed -n '/on the screen/,$p' | grep -q "shows $2" || echo "::error::$2 didn't come: $(tail -5 "$log" | tr '\n' ' ')"
sleep 5
bash Checks/picture.sh "$1"
bash Checks/alive.sh
