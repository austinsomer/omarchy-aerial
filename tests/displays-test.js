"use strict";
// The display map: which workspaces each screen offers, and where it all goes.
const assert = require("assert");
const { logicalSize, displays, arrange, tileAt, groupAt, monitorAt } = require("../app/Displays.js");

// This laptop with its ultrawide, from `hyprctl monitors` and `hyprctl workspaces`.
const MONITORS = [
  { name: "eDP-1", x: 0, y: 0, width: 2560, height: 1600, scale: 1.6, transform: 0, activeId: 3 },
  { name: "DP-2", x: 1600, y: 0, width: 3440, height: 1440, scale: 1, transform: 0, activeId: 11 },
];
const WORKSPACES = [
  { id: 1, name: "1", monitor: "eDP-1" }, { id: 2, name: "2", monitor: "eDP-1" },
  { id: 3, name: "3", monitor: "eDP-1" }, { id: 4, name: "4", monitor: "eDP-1" },
  { id: 5, name: "5", monitor: "eDP-1" }, { id: 11, name: "11", monitor: "DP-2" },
];

function noOverlap(rects, what) {
  for (let i = 0; i < rects.length; i++) {
    for (let j = i + 1; j < rects.length; j++) {
      const a = rects[i], b = rects[j];
      const apart = a.x + a.w <= b.x + 0.5 || b.x + b.w <= a.x + 0.5
                 || a.y + a.h <= b.y + 0.5 || b.y + b.h <= a.y + 0.5;
      assert.ok(apart, `${what} ${i} and ${j} overlap`);
    }
  }
}

const tests = {
  "scale and rotation give the logical size"() {
    assert.deepStrictEqual(logicalSize(MONITORS[0]), { w: 1600, h: 1000 });
    assert.deepStrictEqual(logicalSize({ width: 2560, height: 1440, scale: 1, transform: 1 }), { w: 1440, h: 2560 });
    assert.deepStrictEqual(logicalSize({ width: 2560, height: 1440, scale: 1, transform: 2 }), { w: 2560, h: 1440 });
  },

  "each display offers its own block, labelled 1 to 5"() {
    const list = displays(MONITORS, WORKSPACES, "eDP-1");
    assert.deepStrictEqual(list.map(d => d.name), ["eDP-1", "DP-2"]);
    assert.deepStrictEqual(list[0].spaces.map(s => s.id), [1, 2, 3, 4, 5, 6]);
    assert.deepStrictEqual(list[1].spaces.map(s => s.id), [11, 12, 13, 14, 15, 16]);
    assert.deepStrictEqual(list[1].spaces.map(s => s.name), ["1", "2", "3", "4", "5", "+"]);
    assert.ok(list[1].spaces[0].active && list[1].spaces[0].real);
    assert.ok(!list[1].spaces[1].real);
    assert.ok(list[0].focused && !list[1].focused);
  },

  "a guest workspace stays on the display it landed on, after its own"() {
    const ws = WORKSPACES.concat([{ id: 22, name: "22", monitor: "DP-2" }]);
    const list = displays(MONITORS, ws, "eDP-1");
    const ids = list[1].spaces.map(s => s.id);
    assert.ok(ids.indexOf(22) > ids.indexOf(15), "guest should follow the display's own five");
    assert.strictEqual(list[1].spaces.find(s => s.id === 22).name, "22");
  },

  "an empty guest is left out, one with windows is not"() {
    const ws = WORKSPACES.concat([
      { id: 7, name: "7", monitor: "DP-2", windows: 0 },
      { id: 8, name: "8", monitor: "DP-2", windows: 2 },
    ]);
    const ids = displays(MONITORS, ws, "eDP-1")[1].spaces.map(s => s.id);
    assert.ok(ids.indexOf(7) === -1, "empty guest shown");
    assert.ok(ids.indexOf(8) !== -1, "guest with windows hidden");
  },

  "a full block offers no plus"() {
    const ws = [];
    for (let id = 1; id <= 10; id++) ws.push({ id, name: String(id), monitor: "eDP-1" });
    const list = displays([MONITORS[0]], ws, "eDP-1");
    assert.ok(!list[0].spaces.some(s => s.fresh));
  },

  "side by side displays lay out left to right, nothing overlapping"() {
    const layout = arrange(displays(MONITORS, WORKSPACES, "eDP-1"), 1600, 240);
    assert.strictEqual(layout.groups.length, 2);
    assert.ok(layout.groups[0].x + layout.groups[0].w <= layout.groups[1].x);
    assert.ok(layout.height <= 240);
    noOverlap(layout.groups, "group");
    noOverlap(layout.groups.flatMap(g => g.tiles), "tile");
    for (const g of layout.groups) {
      assert.ok(g.x >= 0 && g.x + g.w <= 1600, "group left the strip");
    }
  },

  "tiles keep their display's shape"() {
    const layout = arrange(displays(MONITORS, WORKSPACES, "eDP-1"), 1600, 240);
    const laptop = layout.groups[0].tiles[0];
    const wide = layout.groups[1].tiles[0];
    assert.ok(Math.abs(laptop.w / laptop.h - 1.6) < 0.01);
    assert.ok(Math.abs(wide.w / wide.h - 3440 / 1440) < 0.01);
  },

  "a portrait display gets tall tiles"() {
    const mons = MONITORS.concat([{ name: "HDMI-A-1", x: 5040, y: 0, width: 2560, height: 1440, scale: 1, transform: 1, activeId: 21 }]);
    const ws = WORKSPACES.concat([{ id: 21, name: "21", monitor: "HDMI-A-1" }]);
    const layout = arrange(displays(mons, ws, "eDP-1"), 2400, 260);
    const side = layout.groups.find(g => g.name === "HDMI-A-1");
    assert.ok(side.tiles[0].h > side.tiles[0].w);
    assert.ok(side.rotated);
  },

  "a display above another is drawn above it"() {
    const mons = [
      { name: "eDP-1", x: 0, y: 1440, width: 2560, height: 1600, scale: 1.6, transform: 0, activeId: 1 },
      { name: "DP-2", x: 0, y: 0, width: 2560, height: 1440, scale: 1, transform: 0, activeId: 11 },
    ];
    const ws = [{ id: 1, name: "1", monitor: "eDP-1" }, { id: 11, name: "11", monitor: "DP-2" }];
    const layout = arrange(displays(mons, ws, "eDP-1"), 1600, 400);
    const top = layout.groups.find(g => g.name === "DP-2");
    const bottom = layout.groups.find(g => g.name === "eDP-1");
    assert.ok(top.y + top.h <= bottom.y, "DP-2 should sit above the laptop");
    assert.ok(layout.height <= 400);
  },

  "stacked displays go compact, with readable tiles, offset as they really sit"() {
    // This laptop under the ultrawide, centred under its left half.
    const mons = [
      { name: "eDP-1", x: 619, y: 1440, width: 2560, height: 1600, scale: 2, transform: 0, activeId: 3 },
      { name: "DP-2", x: 0, y: 0, width: 3440, height: 1440, scale: 1, transform: 0, activeId: 11 },
    ];
    const layout = arrange(displays(mons, WORKSPACES, "eDP-1"), 1280, 192);
    assert.ok(layout.compact);
    assert.ok(layout.height <= 192);
    assert.ok(layout.groups[0].tiles[0].h >= 45, `tiles only ${layout.groups[0].tiles[0].h | 0}px tall`);
    const top = layout.groups.find(g => g.name === "DP-2");
    const bottom = layout.groups.find(g => g.name === "eDP-1");
    assert.ok(top.y + top.h <= bottom.y);
    const topCentre = top.x + top.w / 2, bottomCentre = bottom.x + bottom.w / 2;
    assert.ok(bottomCentre < topCentre - 5, "laptop should sit left of the ultrawide's centre");
    noOverlap(layout.groups.flatMap(g => g.tiles), "tile");
  },

  "side by side stays the roomy layout"() {
    assert.ok(!arrange(displays(MONITORS, WORKSPACES, "eDP-1"), 1600, 240).compact);
  },

  "the map marks its own display at true proportions"() {
    const layout = arrange(displays(MONITORS, WORKSPACES, "eDP-1"), 1600, 240);
    const map = layout.groups[1].map;
    assert.strictEqual(map.filter(m => m.self).length, 1);
    assert.ok(map[1].self);
    assert.ok(Math.abs((map[1].w / map[0].w) - 3440 / 1600) < 0.05);
    assert.ok(map[1].x >= map[0].x + map[0].w - 0.5, "DP-2 should be right of the laptop in the map");
  },

  "hit testing finds tiles first and groups around them"() {
    const layout = arrange(displays(MONITORS, WORKSPACES, "eDP-1"), 1600, 240);
    const t = layout.groups[1].tiles[2];
    assert.strictEqual(tileAt(layout, t.x + t.w / 2, t.y + t.h / 2).id, 13);
    const g = layout.groups[1];
    assert.strictEqual(groupAt(layout, g.x + 4, g.y + 4).name, "DP-2");
    assert.strictEqual(tileAt(layout, g.x + 2, g.y + 2, 0), null);
    assert.strictEqual(groupAt(layout, 1, 1), null);
  },

  "a narrow strip shrinks the tiles rather than overflowing"() {
    const layout = arrange(displays(MONITORS, WORKSPACES, "eDP-1"), 900, 240);
    for (const g of layout.groups) assert.ok(g.x >= 0 && g.x + g.w <= 900 + 0.5);
  },

  "a point past a screen's edge finds the screen it is over"() {
    const mons = [
      { name: "eDP-1", x: 619, y: 1440, width: 2560, height: 1600, scale: 2, transform: 0, activeId: 3 },
      { name: "DP-2", x: 0, y: 0, width: 3440, height: 1440, scale: 1, transform: 0, activeId: 11 },
    ];
    const list = displays(mons, WORKSPACES, "eDP-1");
    // Dragged 200px above the top of the laptop's overview.
    assert.strictEqual(monitorAt(list, 619 + 400, 1440 - 200), "DP-2");
    assert.strictEqual(monitorAt(list, 619 + 400, 1440 + 300), "eDP-1");
    // Left of the laptop, below the ultrawide: nothing there.
    assert.strictEqual(monitorAt(list, 100, 1700), "");
  },

  "nothing to arrange is not a crash"() {
    assert.deepStrictEqual(arrange([], 1600, 240), { height: 0, compact: false, groups: [] });
    assert.deepStrictEqual(displays([], [], ""), []);
  },
};

let failed = 0;
for (const [name, run] of Object.entries(tests)) {
  try {
    run();
    console.log("  ok   " + name);
  } catch (e) {
    failed++;
    console.log("  FAIL " + name + "\n       " + e.message);
  }
}
console.log(failed ? `\n${failed} failing` : `\n${Object.keys(tests).length} passing`);
process.exit(failed ? 1 : 0);
