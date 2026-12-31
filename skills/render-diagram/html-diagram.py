#!/usr/bin/env python3
"""Render a diagram spec (JSON) to one self-contained interactive HTML file.

Usage: html-diagram.py <spec.json> [out.html]
Prints `HTML <abspath>` as the final stdout line. Standard library only.
"""
import html
import json
import os
import sys

KIND_COLORS = {
    "client": ("#a5d8ff", "#1971c2"),
    "api": ("#d0bfff", "#6741d9"),
    "service": ("#b2f2bb", "#2f9e44"),
    "datastore": ("#ffd8a8", "#e8590c"),
    "cache": ("#fcc2d7", "#c2255c"),
    "external": ("#e9ecef", "#343a40"),
}
DEFAULT_COLOR = ("#e9ecef", "#343a40")

NODE_W = 190
NODE_H = 64
COL_GAP = 110
ROW_GAP = 40
PAD = 40
TITLE_H = 56


def fail(message):
    print(f"html-diagram: {message}", file=sys.stderr)
    sys.exit(1)


def load_spec(path):
    try:
        with open(path, encoding="utf-8") as fh:
            spec = json.load(fh)
    except (OSError, json.JSONDecodeError) as exc:
        fail(f"cannot read spec {path}: {exc}")
    nodes = spec.get("nodes")
    if not isinstance(nodes, list) or not nodes:
        fail("spec needs a non-empty 'nodes' list")
    ids = set()
    for node in nodes:
        if not isinstance(node, dict) or not node.get("id") or not node.get("label"):
            fail("every node needs 'id' and 'label'")
        if node["id"] in ids:
            fail(f"duplicate node id '{node['id']}'")
        ids.add(node["id"])
    edges = spec.get("edges", [])
    for edge in edges:
        if edge.get("from") not in ids or edge.get("to") not in ids:
            fail(f"edge refers to an unknown node: {edge}")
    return spec


def layer_nodes(nodes, edges):
    """Longest-path layering. Back edges (cycles) are ignored for layering only."""
    ids = [n["id"] for n in nodes]
    order = {nid: i for i, nid in enumerate(ids)}
    forward = [e for e in edges if order[e["from"]] < order[e["to"]]]
    layer = {nid: 0 for nid in ids}
    for _ in range(len(ids)):
        changed = False
        for e in forward:
            if layer[e["to"]] < layer[e["from"]] + 1:
                layer[e["to"]] = layer[e["from"]] + 1
                changed = True
        if not changed:
            break
    return layer


def layout(spec):
    nodes = spec["nodes"]
    edges = spec.get("edges", [])
    layer = layer_nodes(nodes, edges)
    columns = {}
    for node in nodes:
        columns.setdefault(layer[node["id"]], []).append(node)
    ncols = max(columns) + 1
    max_rows = max(len(v) for v in columns.values())
    width = PAD * 2 + ncols * NODE_W + (ncols - 1) * COL_GAP
    height = TITLE_H + PAD * 2 + max_rows * NODE_H + (max_rows - 1) * ROW_GAP
    pos = {}
    for col, members in columns.items():
        top = TITLE_H + PAD + (max_rows - len(members)) * (NODE_H + ROW_GAP) / 2
        for row, node in enumerate(members):
            x = PAD + col * (NODE_W + COL_GAP)
            y = top + row * (NODE_H + ROW_GAP)
            pos[node["id"]] = (x, y)
    return pos, width, height


def edge_path(p1, p2):
    x1 = p1[0] + NODE_W
    y1 = p1[1] + NODE_H / 2
    x2 = p2[0]
    y2 = p2[1] + NODE_H / 2
    if x2 <= x1:
        # Same column or backwards: route a plain curve below the nodes.
        return f"M{p1[0] + NODE_W / 2},{p1[1] + NODE_H} C{p1[0] + NODE_W / 2},{p1[1] + NODE_H + 60} {p2[0] + NODE_W / 2},{p2[1] + NODE_H + 60} {p2[0] + NODE_W / 2},{p2[1] + NODE_H}", (p1[0] + NODE_W / 2 + p2[0] + NODE_W / 2) / 2, p1[1] + NODE_H + 60
    mid = (x1 + x2) / 2
    return f"M{x1},{y1} C{mid},{y1} {mid},{y2} {x2},{y2}", mid, (y1 + y2) / 2


def render(spec):
    pos, width, height = layout(spec)
    title = html.escape(spec.get("title", "Diagram"))
    parts = []
    edge_svg = []
    for i, e in enumerate(spec.get("edges", [])):
        d, lx, ly = edge_path(pos[e["from"]], pos[e["to"]])
        edge_svg.append(
            f'<path class="edge" data-from="{html.escape(e["from"])}" data-to="{html.escape(e["to"])}" '
            f'd="{d}" marker-end="url(#arrow)"/>'
        )
        if e.get("label"):
            edge_svg.append(
                f'<text class="edge-label" x="{lx:.1f}" y="{ly - 6:.1f}" text-anchor="middle">'
                f'{html.escape(e["label"])}</text>'
            )
    node_svg = []
    for node in spec["nodes"]:
        x, y = pos[node["id"]]
        fill, stroke = KIND_COLORS.get(node.get("kind", ""), DEFAULT_COLOR)
        caption = node.get("caption", "")
        node_svg.append(
            f'<g class="node" data-id="{html.escape(node["id"])}" data-caption="{html.escape(caption)}" '
            f'tabindex="0">'
            f'<rect x="{x}" y="{y}" width="{NODE_W}" height="{NODE_H}" rx="10" fill="{fill}" stroke="{stroke}" stroke-width="2"/>'
            f'<text class="label" x="{x + NODE_W / 2}" y="{y + NODE_H / 2 + 5}" text-anchor="middle">'
            f'{html.escape(node["label"])}</text></g>'
        )
    legend = "".join(
        f'<span class="chip" style="background:{fill};border-color:{stroke}">{html.escape(kind)}</span>'
        for kind, (fill, stroke) in KIND_COLORS.items()
    )
    return f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{title}</title>
<style>
  body {{ margin: 0; font-family: -apple-system, Helvetica, Arial, sans-serif; background: #1f2428; color: #e6e9ec; }}
  header {{ padding: 14px 20px; font-size: 18px; font-weight: 600; }}
  .wrap {{ overflow: auto; padding: 0 20px 20px; }}
  svg {{ background: #ffffff; border-radius: 10px; max-width: 100%; height: auto; }}
  .label {{ font-size: 15px; fill: #1e1e1e; }}
  .edge {{ fill: none; stroke: #868e96; stroke-width: 2; }}
  .edge-label {{ font-size: 12px; fill: #adb5bd; }}
  .edge.hot {{ stroke: #1971c2; stroke-width: 3; }}
  .node {{ cursor: pointer; }}
  .node.hot rect {{ stroke-width: 4; }}
  .node:focus rect {{ outline: none; stroke-width: 4; }}
  #caption {{ margin: 12px 20px; min-height: 22px; font-size: 14px; color: #ffd8a8; }}
  .legend {{ padding: 0 20px 20px; }}
  .chip {{ display: inline-block; margin-right: 8px; padding: 3px 10px; border: 2px solid; border-radius: 12px; color: #1e1e1e; font-size: 12px; }}
</style></head>
<body>
<header>{title}</header>
<div class="wrap">
<svg viewBox="0 0 {width:.0f} {height:.0f}" width="{width:.0f}" xmlns="http://www.w3.org/2000/svg">
  <defs><marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="8" markerHeight="8" orient="auto-start-reverse">
    <path d="M0,0 L10,5 L0,10 z" fill="#868e96"/></marker></defs>
  <text x="{PAD}" y="{PAD + 4}" font-size="20" font-weight="600" fill="#1e1e1e">{title}</text>
  {''.join(edge_svg)}
  {''.join(node_svg)}
</svg>
</div>
<div id="caption">Click a node to see its technical term and highlight its links.</div>
<div class="legend">{legend}</div>
<script>
  const caption = document.getElementById('caption');
  function clearHot() {{
    document.querySelectorAll('.hot').forEach(el => el.classList.remove('hot'));
  }}
  function select(node) {{
    clearHot();
    node.classList.add('hot');
    const id = node.dataset.id;
    document.querySelectorAll('.edge').forEach(edge => {{
      if (edge.dataset.from === id || edge.dataset.to === id) edge.classList.add('hot');
    }});
    caption.textContent = node.querySelector('.label').textContent + ': ' + (node.dataset.caption || 'no caption');
  }}
  document.querySelectorAll('.node').forEach(node => {{
    node.addEventListener('click', () => select(node));
    node.addEventListener('keydown', e => {{ if (e.key === 'Enter' || e.key === ' ') select(node); }});
  }});
</script>
</body></html>
"""


def main(argv):
    if len(argv) < 2 or len(argv) > 3:
        fail("usage: html-diagram.py <spec.json> [out.html]")
    spec_path = argv[1]
    spec = load_spec(spec_path)
    if len(argv) == 3:
        out = argv[2]
    else:
        out = os.path.splitext(spec_path)[0] + ".html"
    out_dir = os.path.dirname(os.path.abspath(out))
    os.makedirs(out_dir, exist_ok=True)
    with open(out, "w", encoding="utf-8") as fh:
        fh.write(render(spec))
    print(f"HTML {os.path.abspath(out)}")


if __name__ == "__main__":
    main(sys.argv)
