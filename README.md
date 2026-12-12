# Flick to Mac

<img src="iPhone/Assets.xcassets/AppIcon.appiconset/Flick.png" width="88" height="88" alt="Flick app icon">

Throw a file from your iPhone to your Mac with a wrist flick. A water ripple follows the throw and lights up the Flick pill at the upper right of your Mac display when the file arrives. The pill shows transfer status with symbols. Hover to see a thumbnail, recent arrivals, and pairing controls. Supported Mac trackpads provide haptic feedback.

[Download the universal Mac receiver](https://github.com/sumitkumarraju/flick-to-mac/releases/download/v1.0.0-beta.3/Flick-Receiver-macOS-universal.zip) · [Release notes and checksum](https://github.com/sumitkumarraju/flick-to-mac/releases/tag/v1.0.0-beta.3) · [Set up the iPhone app](#2-install-flick-on-iphone)

> **Beta.** The Mac receiver is a GitHub download. Build and install the iPhone app through Xcode using your Apple Account. App Store and TestFlight builds are unavailable.

## Requirements

| Device or tool | Minimum |
| --- | --- |
| Mac receiver | macOS 15, Apple silicon or Intel |
| iPhone sender | iOS 18 on a physical iPhone |
| Building from source | Full Xcode and the Apple Metal Toolchain. Tested with Xcode 27.2 |
| Device signing | An Apple Account in Xcode. A free Personal Team works for personal device testing |

For first pairing, keep both devices nearby with Wi-Fi on. Connecting them to the same Wi-Fi network is the simplest way to start. The USB cable is for installing the iPhone app.

## Setup

### 1. Install Flick Receiver on your Mac

1. Download and unzip [Flick-Receiver-macOS-universal.zip](https://github.com/sumitkumarraju/flick-to-mac/releases/download/v1.0.0-beta.3/Flick-Receiver-macOS-universal.zip).
2. Move **Flick Receiver.app** to **Applications** and open it. Hover over the pill below the upper-right menu bar or select **Show Flick Pill** from the Flick menu bar icon. The position leaves room for notch apps such as Vorssaint.
3. The beta is ad hoc signed and has no Apple notarization. If macOS blocks the download, you can [build and run the Mac app from source](#build-from-source). Apple explains the per-app prompt in its [macOS app security guide](https://support.apple.com/en-us/102445).

### 2. Install Flick on iPhone

1. Clone the repository or download its source archive from the release page.

   ```sh
   git clone https://github.com/sumitkumarraju/flick-to-mac.git
   cd flick-to-mac
   open Flick.xcodeproj
   ```

   In Xcode, install **Metal Toolchain** from **Settings → Components** if prompted. You can also run `xcodebuild -downloadComponent MetalToolchain`. The prebuilt Mac receiver does not require this component.

2. In **Xcode → Settings → Apple Accounts**, sign in. In the project editor, select the **Flick iPhone** target, open **Signing & Capabilities**, enable automatic signing, and choose your team. Choose the same team for the **Flick Share** target.
3. If Xcode says the bundle ID is unavailable, select the **Flick project** in the project editor and search its **Build Settings** for **FLICK_IOS_BUNDLE_ID**. Set it to an identifier unique to you, such as `com.yourname.flick`. The extension’s bundle ID and its shared Keychain group derive from that setting.
4. Plug in and unlock your iPhone. Accept **Trust This Computer** if asked. Select the **Flick iPhone** scheme and your physical iPhone as the run destination, then press **Run**.
5. If Xcode requests **Developer Mode**, enable it in **Settings → Privacy & Security → Developer Mode**. Restart, unlock, and confirm **Turn On**. If iOS blocks the first app launch, check the **Developer App** entry in **Settings → General → VPN & Device Management** for a trust prompt.

[Apple’s device setup guide](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device/)

### 3. Pair once and send

1. In the Flick pill on Mac, click **Pair iPhone**. In Flick on iPhone, tap **Pair a Mac** and scan the QR code. You can also use **Copy Key** and paste the pairing key on iPhone. Allow **Local Network** access when asked.
2. Choose a file, photo, or video. Once you see **Ready to flick**, hold the phone still for a beat and give it a quick forward wrist flick. A haptic tap marks the throw. **Send Now** is available for testing or accessible use.
3. The pill shows a down arrow for an incoming file. Once the transfer finishes, the pill shows a checkmark and expands with a water ripple and a file thumbnail. Click **Open Preview** to see it in Quick Look. For formats that Quick Look can’t render, use **Open in App** if you have a compatible viewer.
4. Choose **Save to Downloads** to keep a copy in **Downloads → Flick**. Arrivals stay in temporary storage during the receiver session.

## Send from Photos or Files

Select one item and tap **Share → Flick to Mac**. If it’s hidden, scroll to **More** in the share sheet’s app row. Wait for **Ready to flick**, then flick or tap **Send Now**. Leave the share panel open until the Mac confirms receipt.

Flick to Mac uses your saved pairing and its own encrypted local transfer. Native **AirDrop** is still available in the system share sheet, where iOS asks you to choose a recipient.

## Troubleshooting

| What you see | What to check |
| --- | --- |
| The Flick pill shows a disconnected symbol | Open Flick Receiver, allow Local Network access in **System Settings → Privacy & Security**, and respond to any macOS Keychain prompt for Flick. |
| The Mac is online but receives nothing | Try **Send Now**. Check Local Network access on iPhone and that both devices are on the same Wi-Fi. If the Mac’s pairing key changed, tap the Mac name at the top of Flick, choose **Forget Mac**, and scan the current QR code. |
| **Flick to Mac** is missing from Share | Select one item in Photos or Files, check **More**, and confirm the **Flick Share** extension is signed by the same team as **Flick iPhone**. |
| The wrist flick doesn’t register | Wait for **Ready to flick**, pause for a beat, then tilt the phone forward with a quick wrist movement. Use **Send Now** to check the connection on its own. |
| A large file takes longer to arrive | The pill indicates a transfer as soon as the Mac receives the file metadata. The file thumbnail appears after all bytes arrive. iCloud-backed items may also need to download to the iPhone first. |
| iOS says Flick is unavailable | Reconnect and rerun the **Flick iPhone** scheme in Xcode. Personal Team builds expire and need to be signed and installed again periodically. |

## Build from source

Install **Metal Toolchain** from **Xcode → Settings → Components**, open `Flick.xcodeproj`, and select **Flick Mac** to run the receiver from Xcode. To build a universal Mac ZIP and SHA-256 checksum locally:

```sh
./scripts/package-mac.sh
```

The script writes the archive and checksum to `dist/`. The project uses Apple frameworks and has no third-party package dependencies.

| Directory | Contents |
| --- | --- |
| [iPhone/](iPhone/) | SwiftUI sender, Core Motion gesture, file preparation, and throw animation |
| [Mac/](Mac/) | Bonjour receiver, status pill, and Quick Look previews |
| [Share/](Share/) | The iOS share extension |
| [Shared/](Shared/) | Pairing, encrypted transfer, timing, and shared visual components |

## Privacy and preview status

Files travel directly over the local connection between paired devices. Flick uses Bonjour for discovery, Keychain for the pairing key, and TLS with a pre-shared key for the transfer. Motion samples are processed on the iPhone. Flick sends one file at a time, up to 5 GB.

The beta has been built for both platforms. A live PDF and a 32 MiB test file transferred successfully between iPhone and Mac. Wireless throughput depends on the devices and network. Mac-side preview lifecycle tests verified that previews open and close without stopping the receiver.

## License

Flick is available under the [MIT License](LICENSE).
