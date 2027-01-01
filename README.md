# WinDrop for iPhone

Receives files from a Windows PC the way AirDrop does: Bluetooth announces a share, a pop-up asks, and the files come over Wi-Fi. Everything is kept in its folder in the Files app. It works with the WinDrop program on the PC, which is connected once by scanning a code.

Folders arrive as folders, file by file. The app lists what is in its folder. Swipe a file to the left, hold it, or choose *Select* in the menu to delete; *Open in Files* shows the folder in the Files app. A dot marks what the last share brought and was not opened yet. *Settings* shows what iOS allows, the versions of both programs and until when iOS opens the app, and disconnects it from the PC. A share that doesn't fit on the iPhone is refused before anything arrives.

The workflow builds an unsigned IPA, which has to be signed before an iPhone accepts it, and lets the app receive files in a simulator from a stand-in for the PC (`Checks/pc.py`).

`Windows/Menu.cpp` is the "Send to iPhone" entry in the right-click menu of Windows 11, which starts WinDrop on the PC. GitHub builds it because the PC has no C++ compiler.
