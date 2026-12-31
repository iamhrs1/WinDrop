# WinDrop (trial)

A bare iPhone app that tests whether files from a Windows PC can arrive the way AirDrop does: Bluetooth announces a share, a pop-up asks, and the file comes over Wi-Fi without opening the app. It receives made-up test files only.

The workflow builds an unsigned IPA, which has to be signed before an iPhone accepts it, and checks the download in a simulator against a stand-in for the PC (`Checks/pc.py`).
