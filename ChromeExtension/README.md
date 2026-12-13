# MakerDock for Chrome

Use with MakerDock build 22 or later. Turn on the Chrome option in MakerDock settings, disable the previous extension and load this folder unpacked at chrome://extensions. Reload any existing MakerWorld tabs.

Choose Open in Bambu Studio on a model page. Accept Chrome’s prompt to open MakerDock. The app validates the address, archives the 3MF and sends its working copy to Studio. A standard download stays in Chrome. This extension never registers as Bambu Studio.

Only explicit Studio links on supported hosts triggered by a click are routed. The extension handles anchors and window.open. Other site implementations, including a direct location assignment, may go to Studio as usual. Disable the extension to bypass routing. Disabling the app option alone will reject the request.

For a local development app, run `scripts/package-chrome.sh /path/to/empty-folder` from the repository. Load the **MakerDock-dev-Chrome** folder to target the development scheme. Keep only one MakerDock extension enabled.
