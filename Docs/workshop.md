# 3D Workshop

Open **3D Workshop** in the sidebar to start a conversation or resume one or choose **3D Workshop** in a model’s inspector. The editor works locally. The optional assistant uses the official Codex CLI (tested argument interface 0.177.1) installed in ~/.local/bin, /opt/homebrew/bin or /usr/local/bin. Use **Sign in with ChatGPT** if needed.

Select a part by clicking its mesh. The prompt includes its label and dimensions. Attach a PNG or JPEG to ask about a print defect. Enable Web search to request up to five public model links. Check each result before downloading. Only the URL format is validated locally.

Apply a proposal to preview a box, cylinder, tray, or a resize of one selected mesh. Change millimeter fields and check the result. For a tray, choose an open top, a fitted lid or a hinged lid. Check the assembly and print layout, adjust clearance, and test fit before printing a full set. The hinge uses a separate 1.75 mm filament pin. New shapes replace the preview. Reset returns to the imported geometry. Save a version before starting another change. New shapes and part resizes export mesh geometry only. On supported unsliced Bambu projects you can separately edit global layer height, wall loops and sparse infill. Saving these settings without changing geometry copies the full project. Object-specific overrides may take precedence. Recheck plate layout, dimensions, colors, supports and slicer settings in Bambu Studio. The assistant cannot send commands to a printer.

The MakerWorld button reveals the export and opens the original-model upload form. Choose the appropriate submission type on the site. Only publish work you have rights to share and check the source license for remixes.

## Attach a model

Drop a 3MF, STL, triangle or quad OBJ, or photo into the conversation. You can also search **Recent models** by name. STL and OBJ coordinates are interpreted in millimetres and imported as a mesh. One model can be active at a time. Save a version before replacing it. Attaching a model updates the preview without running an edit.

Paste a MakerWorld model or profile link and send it. MakerDock checks the library for a unique match. If needed, choose the matching download on the site within ten minutes. The app can attach the result when the page and requested profile are identifiable. Otherwise choose the file under Recent models. Supported direct 3MF links download on send. Only send the remaining instructions once the intended file is attached.

## Edit an imported mesh with Fusion

1. Select a part from the list or click a surface on the preview. A yellow dot marks the point. Ask for the change in your own words. You can also name a part in the request.
2. MakerDock provides dimensions, the selected coordinates and normal, sampled cross sections and, when available, two views rendered from the mesh. The assistant can request more sections in two rounds. Check the proposed part numbers, positions and sizes before applying.
3. Choose **Preview edit via Fusion**. Enable the [Fusion desktop MCP server](https://help.autodesk.com/cloudhelp/ENU/ADSKMCP-FusionDesktopMcp/files/ADSKMCP_FusionDesktopMcp_connecting_to_the_fusion_mcp_server_html.html) first. A fixed script builds tool meshes and deforms parts in temporary Fusion documents. MakerDock performs cuts, joins and intersections locally with Euclid, then checks the final geometry through Fusion. It checks the returned mesh for invalid triangles, open edges and inconsistent winding, writes a draft in the project’s Workshop/Drafts folder, then reads it back. Other parts retain their coordinates. Use **Undo edit** to step back, or ask for another change on the current preview.
4. Save a new version or open it in Bambu Studio. The general editor exports geometry only. Review plate placement, materials, supports, colors, layer pauses and slicer settings. Re-slice before printing.

For example, select a tray rim and ask to extend the walls upward by 5 mm while leaving the bottom in place. Or click the side and describe the width, height and depth of a cable slot. Combine cuts, joins, intersections, extruded outlines, copied parts, transforms and regional deformations in a plan of up to 32 steps.

This edits triangle meshes. It cannot recover the original parametric features. Very dense meshes, open surfaces, tangent cuts and self-intersections can fail or require repair. Local deformations need vertices in the selected region. Only the first 64 parts and an explicitly selected part are described to the assistant. Automatic images require Metal and fewer than 600,000 visible triangles. Mesh operations require a closed solid. If verification fails, try using a repaired mesh or changing the overlap between parts.

## Optional recess measurement

For an editable single mesh with one recognized, enclosed vertical insert pocket, **Cross section** compares the original inscribed diameter and height with the entered values. The overlay represents the empty space and keeps the roof fixed. A proposed pocket must fit inside the original. Click **Apply** for a local preview or **Fusion** to build a separate mesh in a new document and verify the changed points. Check the preview before saving. The project-preserving writer requires an unsliced 3MF with a single translated mesh in the main model document. Re-slice in Studio and verify any pause before printing. A measured clearance cannot guarantee physical fit.

The [Fusion desktop MCP server](https://help.autodesk.com/cloudhelp/ENU/ADSKMCP-FusionDesktopMcp/files/ADSKMCP_FusionDesktopMcp_connecting_to_the_fusion_mcp_server_html.html) must be enabled for Fusion verification. The workshop checks the local Codex fusion entry or the default loopback port 27182. Without the server, use local preview or open the original through the Fusion mesh exporter. Manual changes in Fusion require exporting and reattaching the file. MakerDock does not control the desktop or run code written by the chat model.
