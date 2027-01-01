# look.sh <name> <screen> [light|dark] [size of the text]   Puts a picture of one screen into the notes.
xcrun simctl ui "$device" appearance "${3:-light}"
xcrun simctl ui "$device" content_size "${4:-large}"
bash Checks/start.sh "$data/Library/Application Support/log.txt" -look "$2" || exit 1
sleep 5
bash Checks/picture.sh "$1"
