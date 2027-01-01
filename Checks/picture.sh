# Puts a small picture of the simulator's screen into the notes of the run, which need no sign-in.
# A note holds 4096 characters, and a step ten notes.
xcrun simctl io "$device" screenshot "build/$1.png" >/dev/null 2>&1
for quality in 60 40 25 12; do
  sips -s format jpeg -s formatOptions $quality --resampleWidth 400 "build/$1.png" --out "build/$1.jpg" >/dev/null
  [ "$(base64 -i "build/$1.jpg" | tr -d '\n' | wc -c)" -le 34000 ] && break
done
number=0
base64 -i "build/$1.jpg" | tr -d '\n' | fold -w 4000 | while read -r part || [ -n "$part" ]; do
  number=$((number + 1)); echo "::notice title=picture $1 $number::$part"
done
