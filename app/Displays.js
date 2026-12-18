// The strip along the top, as a map of the displays.
//
// The original strip was one row of workspaces, which is right for one screen
// and wrong for two: it could not say which display a workspace lives on, and
// Omarchy numbers each monitor's workspaces in its own block of ten (the
// laptop 1-10, the next monitor 11-20), so a second monitor's desktops were not
// in the row at all. Here every display gets a group of its own, placed where
// the display really is — left of, right of, above or below the others — with
// its workspaces drawn at that display's own shape, so a portrait monitor's
// desktops are tall. Each group carries a small map of the whole arrangement,
// drawn at true proportions the way a display-arranging app draws it, with its
// own display picked out.
//
// Pure functions over plain objects, tested in node like Layout.js.

const SLOTS = 10;
const FILL = 5;

/** Is this transform a quarter turn? Hyprland's 1, 3, 5 and 7 swap width and height. */
function rotated(transform) {
  return (Number(transform) || 0) % 2 === 1;
}

/** A monitor's size in logical pixels, after scale and rotation. */
function logicalSize(mon) {
  const scale = Number(mon.scale) > 0 ? Number(mon.scale) : 1;
  const w = (Number(mon.width) || 0) / scale;
  const h = (Number(mon.height) || 0) / scale;
  return rotated(mon.transform) ? { w: h, h: w } : { w, h };
}

/** Which block of ten a monitor owns, judged by the workspace it is showing. */
function blockOf(activeId) {
  return activeId > 0 ? Math.floor((activeId - 1) / SLOTS) : 0;
}

/** How a workspace is labelled: its slot in its monitor's block, the way the bar labels it. */
function labelOf(id, block, name) {
  const slot = id - block * SLOTS;
  if (slot >= 1 && slot <= SLOTS && (!name || name === String(id))) return String(slot);
  return name || String(id);
}

/**
 * Every display and the workspaces it offers.
 *
 * @param monitors   [{name, x, y, width, height, scale, transform, activeId}]
 * @param workspaces [{id, name, monitor}] as Hyprland has them
 * @param focusedMonitor the name of the monitor that has focus
 * @returns [{name, x, y, w, h, rotated, block, focused, spaces: [{id, name, active, real, fresh}]}]
 *          in left-to-right, top-to-bottom order.
 */
function displays(monitors, workspaces, focusedMonitor) {
  const taken = new Set((workspaces || []).filter(w => w.id > 0).map(w => w.id));
  const out = [];

  for (const mon of monitors || []) {
    if (!mon || !mon.name) continue;
    const size = logicalSize(mon);
    if (size.w <= 0 || size.h <= 0) continue;
    const block = blockOf(mon.activeId);
    const base = block * SLOTS;

    // What is really on this display, guests from an unplugged monitor too --
    // though not an empty guest: a persistent workspace Hyprland parked here
    // with nothing on it is clutter, and offering it as a drop target here
    // would be a promise about which display it belongs to.
    const ids = (workspaces || [])
      .filter(w => w.id > 0 && w.monitor === mon.name)
      .filter(w => (w.id > base && w.id <= base + SLOTS) || w.id === mon.activeId || w.windows !== 0)
      .map(w => w.id);

    // The first five of its block are always offered, as the bar offers them,
    // so there is somewhere to drag a window before you have ever been there.
    for (let slot = 1; slot <= FILL; slot++) {
      const id = base + slot;
      if (!taken.has(id) && ids.indexOf(id) === -1) ids.push(id);
    }

    ids.sort((a, b) => {
      const ownA = a > base && a <= base + SLOTS;
      const ownB = b > base && b <= base + SLOTS;
      if (ownA !== ownB) return ownA ? -1 : 1;
      return a - b;
    });

    const spaces = ids.map(id => {
      const real = (workspaces || []).find(w => w.id === id) || null;
      return {
        id,
        name: labelOf(id, block, real ? real.name : ""),
        active: id === mon.activeId,
        real: real !== null,
        fresh: false,
      };
    });

    // And somewhere past the end of its own block, while there is room in it.
    let next = -1;
    for (let id = base + 1; id <= base + SLOTS; id++) {
      if (!taken.has(id) && ids.indexOf(id) === -1) { next = id; break; }
    }
    const highest = Math.max(...ids.filter(id => id > base && id <= base + SLOTS), base);
    if (next !== -1 && next > highest) {
      spaces.push({ id: next, name: "+", active: false, real: false, fresh: true });
    }

    out.push({
      name: mon.name,
      x: Number(mon.x) || 0,
      y: Number(mon.y) || 0,
      w: size.w,
      h: size.h,
      rotated: rotated(mon.transform),
      block,
      focused: mon.name === focusedMonitor,
      spaces,
    });
  }

  return out.sort((a, b) => (a.x - b.x) || (a.y - b.y) || a.name.localeCompare(b.name));
}

/**
 * Columns of displays: ones that overlap left to right share a column, stacked
 * top to bottom, so a monitor above the laptop is drawn above it.
 */
function columnsOf(list) {
  const cols = [];
  for (const d of list.slice().sort((a, b) => a.x - b.x || a.y - b.y)) {
    const col = cols.find(c => d.x < c.right - 1 && d.x + d.w > c.left + 1);
    if (col) {
      col.items.push(d);
      col.left = Math.min(col.left, d.x);
      col.right = Math.max(col.right, d.x + d.w);
    } else {
      cols.push({ left: d.x, right: d.x + d.w, items: [d] });
    }
  }
  for (const col of cols) col.items.sort((a, b) => a.y - b.y);
  return cols.sort((a, b) => a.left - b.left);
}

const DEFAULTS = {
  pad: 10,        // inside a group, around its tiles
  header: 26,     // the display's name and map
  label: 22,      // under each tile, its workspace number
  tileGap: 12,
  groupGap: 28,
  rowGap: 14,
  maxTile: 130,   // tallest a tile gets, however much room there is
  minTile: 28,
  minGroup: 150,  // wide enough for the header
  margin: 16,     // around the whole strip
  side: 88,       // compact: the name and map beside the tiles, not above them
};

/**
 * Where every group and tile goes inside a strip `width` wide and at most
 * `maxHeight` tall. Tiles keep their display's shape; one tile height is found
 * for the whole strip so every display's desktops read at the same scale.
 *
 * Displays stacked above one another make the strip compact: two rows of the
 * ordinary group, header above and labels below, eat a quarter of a laptop's
 * height and leave the tiles too small to read. Compact groups put the name
 * and map beside the tiles and the workspace number inside each tile.
 *
 * @returns {height, compact, groups: [{name, x, y, w, h, focused, map: [{x, y, w, h, self}],
 *           tiles: [{id, name, active, real, fresh, x, y, w, h}]}]}
 */
function arrange(list, width, maxHeight, options) {
  const o = Object.assign({}, DEFAULTS, options || {});
  if (!list || list.length === 0 || width <= 0) return { height: 0, compact: false, groups: [] };

  const cols = columnsOf(list);
  const compact = o.compact !== undefined ? !!o.compact : cols.some(c => c.items.length > 1);

  function groupSize(d, th) {
    const tw = th * (d.w / d.h);
    const n = d.spaces.length;
    const inner = n * tw + Math.max(0, n - 1) * o.tileGap;
    if (compact) {
      return {
        w: o.pad * 2 + o.side + inner,
        h: o.pad * 2 + Math.max(th, 40),
        tw,
        inner,
      };
    }
    return {
      w: Math.max(o.minGroup, inner + o.pad * 2),
      h: o.pad + o.header + th + o.label + o.pad,
      tw,
      inner,
    };
  }

  function measure(th) {
    let total = 0;
    let tallest = 0;
    for (const col of cols) {
      let w = 0;
      let h = 0;
      col.items.forEach((d, i) => {
        const s = groupSize(d, th);
        w = Math.max(w, s.w);
        h += s.h + (i ? o.rowGap : 0);
      });
      col.w = w;
      col.h = h;
      total += w;
      tallest = Math.max(tallest, h);
    }
    total += Math.max(0, cols.length - 1) * o.groupGap;
    return { w: total, h: tallest };
  }

  const roomW = width - o.margin * 2;
  const roomH = maxHeight - o.margin * 2;
  const fits = th => { const m = measure(th); return m.w <= roomW && m.h <= roomH; };

  let th = o.maxTile;
  if (!fits(th)) {
    let lo = o.minTile;
    let hi = o.maxTile;
    for (let i = 0; i < 30; i++) {
      const mid = (lo + hi) / 2;
      if (fits(mid)) lo = mid; else hi = mid;
    }
    th = lo;
  }
  const size = measure(th);

  // The map in each header: the whole arrangement at true proportions.
  const left = Math.min(...list.map(d => d.x));
  const top = Math.min(...list.map(d => d.y));
  const spanW = Math.max(...list.map(d => d.x + d.w)) - left;
  const spanH = Math.max(...list.map(d => d.y + d.h)) - top;
  const mapH = compact ? 22 : o.header - 10;
  const mapScale = Math.min(mapH / spanH, (compact ? o.side - 16 : mapH * 3) / spanW);

  const groups = [];
  let x = (width - size.w) / 2;
  for (const col of cols) {
    let y = o.margin;
    for (const d of col.items) {
      const s = groupSize(d, th);
      // Where the display sits across its column, so a laptop centred under
      // the left half of an ultrawide is drawn under the left half of it.
      const span = Math.max(1, col.right - col.left);
      const centre = (d.x + d.w / 2 - col.left) / span;
      const gx = x + Math.min(col.w - s.w, Math.max(0, centre * col.w - s.w / 2));
      const tilesLeft = compact ? gx + o.pad + o.side : gx + (s.w - s.inner) / 2;
      const tileTop = compact ? y + (s.h - th) / 2 : y + o.pad + o.header;
      groups.push({
        name: d.name,
        x: gx,
        y,
        w: s.w,
        h: s.h,
        focused: d.focused,
        rotated: d.rotated,
        mapW: spanW * mapScale,
        mapH: spanH * mapScale,
        map: list.map(m => ({
          x: (m.x - left) * mapScale,
          y: (m.y - top) * mapScale,
          w: Math.max(2, m.w * mapScale),
          h: Math.max(2, m.h * mapScale),
          self: m.name === d.name,
        })),
        tiles: d.spaces.map((space, i) => Object.assign({}, space, {
          monitor: d.name,
          x: tilesLeft + i * (s.tw + o.tileGap),
          y: tileTop,
          w: s.tw,
          h: th,
        })),
      });
      y += s.h + o.rowGap;
    }
    x += col.w + o.groupGap;
  }

  return { height: size.h + o.margin * 2, compact, groups };
}

/** The tile under a point, or null. Generous by a few pixels: a drop that looks like it is on a tile should count. */
function tileAt(layout, px, py, slack) {
  const s = slack === undefined ? 10 : slack;
  for (const g of layout.groups) {
    for (const t of g.tiles) {
      if (px >= t.x - s && px <= t.x + t.w + s && py >= t.y - s && py <= t.y + t.h + s) return t;
    }
  }
  return null;
}

/** The display group under a point, or null. */
function groupAt(layout, px, py) {
  for (const g of layout.groups) {
    if (px >= g.x && px <= g.x + g.w && py >= g.y && py <= g.y + g.h) return g;
  }
  return null;
}

/**
 * Which display a point in the whole desktop's logical coordinates is on, or
 * "". A window dragged off the edge of one screen's overview is still reported
 * to that screen (the button holds the pointer there), at a position past its
 * edge; adding that screen's origin gives this point.
 */
function monitorAt(list, gx, gy) {
  for (const d of list || []) {
    if (gx >= d.x && gx < d.x + d.w && gy >= d.y && gy < d.y + d.h) return d.name;
  }
  return "";
}

if (typeof module !== "undefined") {
  module.exports = { rotated, logicalSize, blockOf, labelOf, displays, columnsOf, arrange, tileAt, groupAt, monitorAt };
}
