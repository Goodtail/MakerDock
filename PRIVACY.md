# Privacy

Applies to the official MakerDock 0.1.3 public DMG.

MakerDock keeps its model library on your Mac. It does not operate an account service, upload the library to a MakerDock server, or include analytics. An optional local printer connection uses a LAN access code that you supply; no Bambu cloud credentials are requested.

## Stored locally

- Copies of imported 3MF files and their extracted previews and metadata.
- Original file locations and access bookmarks for folders you select.
- Categories, tags, favorites, notes, original page links, and print records you save.
- Printer/profile preferences and cached local print-time calculations.
- Print queue order, start/end timestamps, and any confirmed association with a connected printer job.

The library is stored in `~/Library/Application Support/com.ninepiece.app.mac.makerdock/`. The development app uses a separate `.dev` directory. Trash is recoverable inside the library; it is not immediate erasure. Copies outside MakerDock and system backups are managed separately. Removing the app alone does not delete its library.

## App updates

The production app uses Sparkle to check GitHub Releases daily and download signed updates by default. GitHub and its file hosting providers receive ordinary request data including your IP address and the updater’s user agent. System profiling is disabled. No library files, conversation content, or printer information are attached to update requests. Turn off checks or automatic downloads in **Settings → General**. Manual checks remain available in the MakerDock menu.

## Other applications and websites

MakerWorld pages, source links, and My Collections open in the app's WebKit browser. WebKit sends requests to MakerWorld and its site resources and retains cookies and website data, including your sign-in session, locally. MakerDock does not copy credentials or cookies out of WebKit. The My Collections shortcut reads the account navigation link displayed by the website when you request it; it does not fetch your collection contents through a private API. You can also choose to open a page in your system browser. The websites' own policies apply. Opening a model or calculating a time launches the separately installed official Bambu Studio, which has its own behavior and privacy policy. MakerDock gives it a working copy or temporary calculation copy.

Downloads you start in the embedded browser can be archived with their observed public model URL. Explicit Studio links inside the embedded browser download the requested file, retain its source page, and open a working copy in the separately installed official Studio. A small script handles trusted clicks, Command-click tabs, and the public model link visible in a clicked dialog. It does not read cookies, intercept network requests, or read private API responses. Experimental network capture, automated profile metadata extraction, and generic remote URL handoffs remain disabled in the public DMG.

The browser keeps tab state while the app is running and stores the last visited model page locally. Reopening a page after relaunch does not restore its complete history, forms, or scroll state. Opening a model in Autodesk Fusion exports an STL mesh using a compatible installed Studio and passes it to the separately installed Fusion application. These applications have their own privacy policies.

## Optional local printer connection

If enabled in Settings, MakerDock connects to the private IP address and serial number you enter. The LAN access code is stored in macOS Keychain, separately for development and production. It is not written into the model library or application logs. Local files store the connection address, serial, enabled state, confirmed job association, reported status and timestamps, and observed filament information. MakerDock reads status over a verified TLS connection on the local network and sends no print commands. It does not import cloud print history or measure actual filament consumption. Disconnect disables reconnection; Forget removes the saved connection and Keychain code. Existing print records are preserved. See [printer connection](Docs/printer-connection.md).

## This website

The landing page is hosted on Vercel and has no application analytics or advertising scripts. Your appearance preference is saved in your browser's local storage. Vercel receives ordinary request information needed to serve the site; GitHub serves release downloads and source code under its own policies. Website screenshots contain original demonstration models, not a user's library.

## Support and contributions

Only share models, screenshots, logs, and diagnostic files you are comfortable making public. Remove personal paths, signed download URLs, authentication data, and creator files that you cannot redistribute before filing an issue. No automatic diagnostic upload is performed by MakerDock.

## Browser history and projects

MakerDock stores eligible MakerWorld tab URLs, titles and up to 300 recent pages in the local library. Clear history in the browser history panel. Open tabs remain separate. A collection index contains links and names from the loaded page only when you choose to add them. Remove indexed links individually. The project directory holds editable files and may sync if you select a cloud folder.

The optional unpacked Chrome extension forwards a requested Studio link with its model and profile URLs through the MakerDock scheme. Enable this in settings only if you want external applications to be able to trigger downloads from supported hosts and launch Studio. A custom URL does not authenticate the sender.

### Optional 3D Workshop

The local editor works without an account. Opening the workshop checks the installed Codex CLI sign-in status and requests the available model list from its local app server. The model and reasoning effort you choose are stored with the conversation. Sign-in is handled by that CLI. MakerDock does not read the OAuth token. Sending a question shares the question, up to five recent exchanges, project name, printer and process presets, materials, the current design and recent proposed dimensions, clearances, process values, selected part description, and any image attached to that request with Codex. When enabled, web search may share search terms with search providers. Account terms and usage limits apply.

MakerDock saves drafts, conversation history, copies of attached images, and modeling settings locally in the project’s Workshop folder. This includes unsent drafts. A folder synced by another service may also sync these files. A local bookmark remembers the last chat. Projects can also contain geometry exports and editable files. Delete those separately when removing a project. Only send content you want to share. MakerDock does not publish models automatically. The MakerWorld button prepares a file and opens the website so you can review licensing, attribution, and submission.

### Workshop attachments in development build 28

The workshop imports local model copies into the library. Recognized direct asset links are omitted from saved drafts. Sending a request can include the model filename, a summary of up to 24 parts and measured recess dimensions. MakerDock does not attach the entire mesh to the Codex prompt. Opening the workshop checks local Fusion MCP availability. Choosing Fusion can send the selected mesh and numeric edits to the local Fusion server for a new document. Fusion's own storage and sync preferences apply.

### Fusion editing in development build 29

When you send a message with a model attached, the assistant receives a summary of up to 64 parts plus the selected part, sampled section lines, the selected point and surface normal, and up to two locally rendered views of the selection or assembly. It may request more section measurements for the same question. These views contain model geometry only. The complete mesh stays out of the chat input.

Applying a Fusion plan exchanges numeric geometry and validated steps through temporary files with the local Fusion MCP server. MakerDock closes the temporary design after the operation. Checkpoints remain in the local project's Workshop/Drafts folder, including drafts you undo. Removing the model from the conversation does not erase these files.
