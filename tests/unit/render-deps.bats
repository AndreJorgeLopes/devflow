#!/usr/bin/env bats
# tests/unit/render-deps.bats — npm dep resolution order (Phase D: D1).
# Order under test: globals -> ~/.devflow/render-deps cache -> consent install (no -g/sudo).
# Uses a self-contained branching npm stub (root -g vs install --prefix) per the plan.

load '../helpers/common'
load '../helpers/assertions'

setup() {
  REPO="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  MOCK="${BATS_TEST_TMPDIR}/bin"; mkdir -p "$MOCK"
  # branching npm stub: 'root -g' -> empty dir (no deps); 'install --prefix DIR ...' -> create node_modules/<pkgs>
  cat > "$MOCK/npm" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "root" ] && [ "$2" = "-g" ]; then echo "/nonexistent-global-root"; exit 0; fi
if [ "$1" = "install" ] || [ "$1" = "i" ]; then
  pfx=""; while [ $# -gt 0 ]; do [ "$1" = "--prefix" ] && { pfx="$2"; shift; }; shift; done
  mkdir -p "$pfx/node_modules/canvas" "$pfx/node_modules/excalidraw-to-svg" "$pfx/node_modules/@resvg/resvg-js" "$pfx/node_modules/@excalidraw/utils/dist"
  # the resolver also requires the UMD bundle itself (see RENDER_UMD_REL)
  : > "$pfx/node_modules/@excalidraw/utils/dist/excalidraw-utils.min.js"; exit 0
fi
exit 0
EOF
  chmod +x "$MOCK/npm"
  cat > "$MOCK/node" <<'EOF'
#!/usr/bin/env bash
echo "v25.0.0"; exit 0
EOF
  chmod +x "$MOCK/node"
  export PATH="$MOCK:$PATH"
  export DEVFLOW_RENDER_CACHE="${BATS_TEST_TMPDIR}/render-deps"
  export DEVFLOW_RENDER_ASSUME_YES=1   # bypass consent in tests
  source "${REPO}/lib/utils.sh"; source "${REPO}/lib/render-deps.sh"
}

@test "resolver installs into the cache when globals lack the deps" {
  run render_deps_resolve
  assert_success
  assert [ -d "${DEVFLOW_RENDER_CACHE}/node_modules/canvas" ]
  assert_output --partial "${DEVFLOW_RENDER_CACHE}"   # echoes the chosen NODE_PATH dir
}

@test "resolver reuses the cache on a second call without reinstalling" {
  render_deps_resolve >/dev/null
  run render_deps_resolve
  assert_success
}

@test "generated manifest pins @excalidraw/utils via dependencies AND overrides" {
  # 0.1.4+ went ESM-only and broke the jsdom <script> load path; excalidraw-to-svg's own
  # range is "^0.1.2", so only an overrides entry holds the transitive copy at 0.1.2.
  render_deps_resolve >/dev/null
  assert [ -f "${DEVFLOW_RENDER_CACHE}/package.json" ]
  run jq -r '.dependencies["@excalidraw/utils"]' "${DEVFLOW_RENDER_CACHE}/package.json"
  assert_output "0.1.2"
  run jq -r '.overrides["@excalidraw/utils"]' "${DEVFLOW_RENDER_CACHE}/package.json"
  assert_output "0.1.2"
}

@test "resolver skips a global tree carrying the ESM layout and installs into the cache" {
  # the failure that started this: excalidraw-to-svg's "^0.1.2" pulls the ESM 0.1.5, and a
  # dirs-only check would hand that tree to the exporter and fail deep inside the renderer
  local gr="${BATS_TEST_TMPDIR}/globals"
  mkdir -p "${gr}/canvas" "${gr}/excalidraw-to-svg" "${gr}/@resvg/resvg-js" "${gr}/@excalidraw/utils/dist/prod"
  : > "${gr}/@excalidraw/utils/dist/prod/index.js"
  cat > "${MOCK}/npm" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "root" ] && [ "\$2" = "-g" ]; then echo "${gr}"; exit 0; fi
if [ "\$1" = "install" ] || [ "\$1" = "i" ]; then
  pfx=""; while [ \$# -gt 0 ]; do [ "\$1" = "--prefix" ] && { pfx="\$2"; shift; }; shift; done
  mkdir -p "\$pfx/node_modules/canvas" "\$pfx/node_modules/excalidraw-to-svg" "\$pfx/node_modules/@resvg/resvg-js" "\$pfx/node_modules/@excalidraw/utils/dist"
  : > "\$pfx/node_modules/@excalidraw/utils/dist/excalidraw-utils.min.js"; exit 0
fi
exit 0
EOF
  chmod +x "${MOCK}/npm"

  run render_deps_resolve
  assert_success
  assert_output "${DEVFLOW_RENDER_CACHE}/node_modules"   # the cache, NOT the ESM global tree
}

@test "resolver rejects a tree that has the package dirs but no UMD bundle" {
  # the ESM layout installs @excalidraw/utils/dist/prod/index.js and no flat bundle
  local nm="${BATS_TEST_TMPDIR}/esm/node_modules"
  mkdir -p "${nm}/canvas" "${nm}/excalidraw-to-svg" "${nm}/@resvg/resvg-js" "${nm}/@excalidraw/utils/dist/prod"
  : > "${nm}/@excalidraw/utils/dist/prod/index.js"
  run _render_deps_have "$nm"
  assert_failure
}
