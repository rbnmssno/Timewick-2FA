# Timewick 2FA native implementation notes

The design preview uses sample records. The following behavior belongs to the planned macOS application.

## QR import

- The plus button opens a choice of Mac camera, image file, dropped image, or pasted image. Request camera access when the user chooses the camera. Offer image import when a camera is unavailable or permission is declined.
- In the image drop area, place Choose Image… and Paste below the drop instruction. Highlight the area while a file is dragged over it and clear the highlight when the drag leaves, is cancelled, or completes. The camera captures each QR automatically in the native app. “Scan sample QR” advances the design preview.
- Recognize both a service enrollment QR (`otpauth://`) and a Google Authenticator transfer QR (`otpauth-migration://`) from any image source. The latter may contain several accounts and may be one part of a larger export. Support depends on the export formats verified against fixtures.
- Collect distinct parts from one batch in any order. Show progress using the batch’s actual size. Rescanning a part keeps the same progress. Offer to restart if a different transfer appears. Leaving the scan flow discards the pending batch.
- Review the complete decoded collection before writing to Keychain. Show the service and account, flag entries already present, and let the user choose. Accept compatible records in newer exports and report unsupported account types or parameters. A matching display name alone cannot identify a duplicate. If the same label carries a different credential, let the user decide how to keep it.
- Preserve the credential type, secret bytes, and supported algorithm and digit settings. Respect the period of a time-based account. Preserve the counter of a counter-based account and provide an explicit advance action for that type.
- Decode images in memory. Keep QR payloads and secrets out of logs, preview artwork, and diagnostic exports. A failed save or retry must leave an accurate account list without creating duplicates.

## Daily use and settings

Use the approved translucent panel, a plain plus button, and the six-segment timer. Derive each time-based code and its remaining time from one clock sample. Copy the displayed digits without spaces. Respect macOS Reduce Transparency and Reduce Motion.

Use the macOS system font throughout. Set codes in regular-weight system digits with tabular spacing. Keep their color and weight steady on pointer hover, with a separate focus indicator for keyboard navigation.

Let the window material and system shadow define the panel edge. Avoid a custom light stroke around the glass. Use a borderless Back control at the lower left of each nested screen. Give the final Import action the prominent accent fill at the lower right of Review. Back and Escape return to the previous screen and restore focus to the control that opened it.

Start with the appearance of macOS. In Settings, offer Light and Dark in a compact native segmented control and remember the selection. Host the panel inside the content view of a regular, untinted AppKit Liquid Glass surface. Show a checkmark beside the selected code visibility option and persist that choice across launches. While dragging a site, its name follows the pointer and an insertion line marks its destination. Keep keyboard and VoiceOver access to accounts and settings.

## Release verification

Exercise service QR enrollment and Google transfers with synthetic single-part and multipart fixtures. Cover repeated and out-of-order parts, cancellation, duplicate labels, counter preservation, and unsupported payloads. Check time-based codes against the published test vectors and verify Keychain access after relaunching an updated build. Refresh the English screenshots from the signed native build and add installation instructions and a working download link when a release is available. [RFC 6238, Appendix B](https://www.rfc-editor.org/rfc/rfc6238#appendix-B)
