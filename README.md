# WinDrop for iPhone

Receives files from a Windows PC the way AirDrop does: Bluetooth announces a share, a pop-up asks, and the files come over Wi-Fi. Photos and videos go to Photos, everything else to the Files app. It works with the WinDrop program on the PC, which is connected once by scanning a code.

The workflow builds an unsigned IPA, which has to be signed before an iPhone accepts it, and lets the app receive files in a simulator from a stand-in for the PC (`Checks/pc.py`).
