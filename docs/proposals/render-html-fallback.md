# Proposal: HTML fallback for render-diagram

## Problem

`render-diagram` exports an Excalidraw file to PNG and shows it with the Read tool. That path works only when the session can display images. In a terminal session it does not, so the output is lost.

The Excalidraw path is also expensive in tokens. A full run reads about 45 KB of references (SKILL.md 14.8 KB, five reference files about 29 KB), and the agent then writes a full Excalidraw JSON with bindings, which is large and error-prone.

## Proposal

1. **Two surfaces, one skill.**
   - `app` (a desktop or cloud app that shows images inline): keep the current Excalidraw/PNG path.
   - `terminal` (any other surface, and the default when the surface is unknown): produce a standalone HTML file and print its path.
2. **Surface is declared, not guessed.** The surface is read from `DEVFLOW_RENDER_SURFACE` (`app` or `terminal`). If the variable is unset, the skill uses `terminal`. A wrong guess then costs only an HTML file, not a lost image. Automatic detection is an open question (see below).
3. **The agent writes a small spec, not Excalidraw JSON.** The spec is a JSON document with `nodes` (id, label, caption, kind) and `edges` (from, to, label). About 30 lines for a 6-node diagram, instead of several hundred lines of bound elements.
4. **A stdlib-only Python generator** (`html-diagram.py`) lays out the spec and writes one self-contained HTML file: inline SVG, colors by kind, a caption panel, and click-to-highlight of connected edges. No browser, no npm, no network.
5. **The skill prints the file path** as its final line (`HTML <abspath>`), and the answer ends with a `file://` link.
6. **Reference files are read only on the `app` path.** The `terminal` path loads only the spec format, which cuts the reference reads from about 45 KB to about 2 KB.

## What does not change

- The `app` path, its Excalidraw pipeline and its dependencies.
- The complexity rating (simple / moderate / complex) and when to offer a diagram.
- Persisting to a doc: the HTML file sits next to the doc, and the doc links it.

## Expected token effect (to measure)

| Step | Today (Excalidraw) | Proposed (`terminal`) |
|---|---|---|
| Reference reads | about 45 KB | about 2 KB (spec format only) |
| Diagram authoring | full Excalidraw JSON | JSON spec, about 30 lines per 6 nodes |
| Render | npm globals, canvas, resvg | none (stdlib Python) |

These are estimates from file sizes. They are not measured token counts. The measurement method is in the open items below.

## Test scenario

`docs/proposals/examples/sample-spec.json` renders to `docs/proposals/examples/sample-diagram.html`. The sample covers a client, API gateway, two services, a datastore, a cache and an external provider, so it exercises every node kind and a fan-out with a label.

## Rejected

- **Skip the step in terminals.** Loses the diagram for the user. Rejected on the user's instruction.
- **Find a better terminal image renderer (sixel, kitty protocol).** Each terminal supports a different protocol, and the image still costs the same tokens as Excalidraw. Rejected for now.
- **Mermaid instead of a custom layout.** Mermaid needs a JavaScript runtime or a network fetch to render in the browser. The stdlib generator needs neither.

## Open questions

1. **Automatic surface detection.** I could not verify from the local Claude Code binary which entrypoint value means a desktop app. Recommendation: keep the declared variable, and set it in the app's launch environment after one check from the app.
2. **Layout quality for large graphs.** The layered layout is simple. Recommendation: keep it below about 12 nodes, which is the existing skill limit, and revisit if reviewers complain.
3. **Token measurement.** Recommendation: run the same ticket once with each path and read per-skill token counts from Langfuse traces, since `totalCost` is still `null`.
