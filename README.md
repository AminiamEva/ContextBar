# ContextBar

<img src="Resources/AppIcon.svg" width="80" height="80" alt="ContextBar app icon">

ContextBar puts useful controls for your current app into the macOS menu bar. On a MacBook with a camera notch, the controls sit on both sides of it when there is room. Click a button or use the top edge of your built-in trackpad.

## Install

ContextBar requires **an Apple Silicon Mac and macOS 14 or later**.

1. Download **ContextBar-arm64.zip** from the newest [release](https://github.com/AminiamEva/ContextBar/releases).
2. Unzip it, move **ContextBar.app** to **Applications**, and open it.
3. Open **Status…** from the ContextBar menu and grant **Accessibility** so ContextBar can place controls and run app commands. If Option doesn't respond, use **Open Input Monitoring…** in the same window.

If a permission looks enabled but **Status…** shows it as missing, check that **Running copy** points to the app in **Applications**. Add that copy in System Settings and use **Restart ContextBar**.

## Updates

Updates are manual by default. Choose **Check for Updates… → Update and Restart** to install a verified update directly in ContextBar.

For background updates, turn on **Install updates automatically** under **Settings… → Updates** and select a **Check frequency**. ContextBar checks every six hours by default when automatic updates are on and installs verified updates when you quit.

## Use ContextBar

- **Click** a menu-bar button to use it. The available actions change with the active app and window. Supported players show **Play** or **Pause** according to their current state. Volume and brightness buttons briefly show the new level in the upper-right corner when your hardware supports adjustment.
- **Screenshot** opens the macOS Screenshot toolbar. Keep **Shift–Command–5** enabled under **System Settings → Keyboard → Keyboard Shortcuts → Screenshots**.
- **Hold Option** and slide one finger across the top edge of the built-in trackpad to select a control. Keep holding Option and press, or lift and tap the same spot to confirm.
- Open the **ContextBar menu** to find more actions or pin your favorite apps. The menu also gives you access to controls when there's too little room beside the notch.

For web audio and video in Microsoft Edge, choose **Set Up Edge Media…** in ContextBar. In `edge://extensions`, enable **Developer mode**, choose **Load unpacked**, and select the **EdgeMedia** folder shown in Finder. Reload the playback tab after setup. If the extension was already installed, reload it in `edge://extensions` after updating ContextBar to enable the new play and pause controls.

## Experimental playback controls

Progress bars and sliders are off by default. To try them, open **Settings… → Experimental** and turn on **Enable progress bars and sliders**. When ContextBar detects a supported player, drag the progress bar and release to seek.
