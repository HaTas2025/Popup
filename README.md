# Popup

A narrow window list for macOS. It shows the titles of all open windows in a column and unfolds when the mouse pointer moves over it.

The app is in German on German systems and in English everywhere else.

<p align="center"><img src="docs/popup.png" width="270" alt="The Popup window with a system request, two pinned windows and two other windows"></p>

## Features

- **Click** brings a window to the front, a **second click** puts it back.
- **Keep on top:** pin a window with the pin button or drag it to the top section. The order is its rank.
- **Arrow button:** minimizes every window without a rank; a second click brings them back.
- **Close several:** tick the boxes, then click the red row, drag one of them onto it, or drag one out of Popup.
- **System requests** (permission and password dialogs) are shown in red at the top and brought to the front. You still click in the original dialog.

## Limitations

- macOS does not let an app keep another app's window permanently on top. Popup raises pinned windows again, **and keyboard focus moves there too**. The pause button turns this off.
- Popup only sees windows on the current Space.
- System request detection has not been tried with every kind of dialog.
- Some apps close windows without asking.
- Developed and tried on macOS 27.3 (Apple silicon). Popup uses the private function `_AXUIElementGetWindow`, so a macOS update can break it.

## Build

Requires the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/HaTas2025/Popup.git
cd Popup
sh build.sh ~/Applications
open ~/Applications/Popup.app
```

Then allow Popup to control your Mac in System Settings, Privacy & Security (Accessibility; the wording differs between macOS versions). This is a far-reaching permission: read the code before you grant it.

### Your own certificate (recommended)

Without a certificate you have to grant the permission again after every rebuild. To avoid that, open Keychain Access and use the Certificate Assistant to create a self-signed certificate named **Popup Signing** of type **Code Signing**. `build.sh` picks it up automatically. When macOS asks during signing, choose "Allow", not "Always Allow".

## Privacy

Popup makes no network connections and stores no window titles.

## License

[MIT](LICENSE)

---

A tool by [run24ai.de](https://run24ai.de)
