# Timewick 2FA

[![Timewick 2FA with its mint flame icon and native macOS window showing three sample accounts](images/social-preview.jpg)](images/overview.webp)

An offline two-factor authenticator for macOS. Import accounts from a Google Authenticator transfer QR or a setup QR, then click a code to copy it. Your accounts stay in your Mac’s Keychain.

[**Download Timewick 2FA for Apple silicon**](https://github.com/rbnmssno/Timewick-2FA/releases/latest/download/Timewick-2FA-macOS-arm64.zip) · macOS 26 or later

## Install

Unzip the download, move **Timewick 2FA.app** to **Applications**, and open it. This release is ad hoc signed and has not been notarized by Apple. You can also build the app from source.

## Add accounts

Click **+** or press **⌘N**. To transfer accounts from Google Authenticator, choose **Transfer accounts → Export accounts** on your phone, then **Scan from a phone** in Timewick 2FA. Show each QR to the camera. Timewick 2FA assembles the parts in any order and lets you review the accounts before saving them. [Google’s transfer instructions](https://support.google.com/accounts/answer/1066447?hl=en)

Drop a screenshot onto the app window or Dock icon, use **Choose Image…**, or paste an image with **⌘V**. These paths accept both standard enrollment codes and Google Authenticator exports. A second copy of the same credential is marked **Already added**.

| Review a transfer | Settings |
| --- | --- |
| ![Two new accounts selected and an existing account skipped](images/transfer.webp) | ![Light and Dark themes and code visibility options in Settings](images/settings.webp) |

## Daily use

- The six marks under a time-based code show how long it has left.
- Click a time-based code to copy the displayed digits, including leading zeros. The clipboard entry is marked as concealed and cleared at expiry or after 30 seconds, whichever comes first, if you have not copied something else.
- Drag a site by its name and drop it between accounts. Timewick 2FA remembers the order when you reopen it.
- For a counter-based account, use **Next code** when you need to advance the counter. Copying the code keeps its current value.
- Open **Settings** with **⌘,** to choose **Light** or **Dark** and whether to show codes all the time or reveal them on hover or focus. Control-click an account to remove it.
- Accounts and their secrets are stored together in the local macOS Keychain. Timewick 2FA requests camera access when you open the scanner. QR decoding and code generation run on the Mac. Keep your service recovery codes before removing an account from the original authenticator.

## Build and run

Build on macOS 26 or later with Xcode 26 or later installed.

```sh
swift test
./scripts/build.sh
open "dist/Timewick 2FA.app"
```

The script builds for the current Mac architecture and writes **Timewick 2FA.app** and **Timewick 2FA.zip** to `dist/`. Local builds use an ad hoc signature by default. To use a consistent signing identity across upgrades, set `TIMEWICK_SIGN_IDENTITY` to your code-signing identity before building.

For the original interactive design, open [the design preview](design/preview.html). It uses fictional accounts. The gallery above shows the native app with test credentials.
