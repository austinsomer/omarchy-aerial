import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import qs.Commons
import qs.Commons as Commons
import "../app/Layout.js" as Layout
import "../app/Displays.js" as Displays

// One screen's worth of overview.
//
// Every monitor gets one of these, each spreading its own workspace's windows,
// because a second screen that merely dims while you are looking for a window
// on it is worse than no overview at all. The strip belongs to the screen you
// were pointing at: a map of every display, each with its own workspaces, so
// a window can be carried to any of them from here.
PanelWindow {
  id: surface

  required property var overlay
  required property var screenInfo

  screen: surface.screenInfo
  visible: overlay.opened
  color: "transparent"
  WlrLayershell.namespace: "omarchy-aerial"
  WlrLayershell.layer: WlrLayer.Overlay
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }

  // Only the screen you swiped on grabs the keyboard; two surfaces both
  // claiming it exclusively is a fight nobody wins. And only once the overview
  // is actually open — a swipe still in progress must not take keys from the
  // window underneath.
  WlrLayershell.keyboardFocus: surface.leading && overlay.active
                               ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

  // A swipe in progress should not swallow clicks meant for the desktop.
  mask: overlay.active ? null : emptyRegion
  Region { id: emptyRegion }

  readonly property string monitorName: surface.screenInfo ? surface.screenInfo.name : ""
  readonly property var monitor: (Hyprland.monitors.values || []).find(m => m.name === surface.monitorName) || null
  readonly property bool leading: surface.monitorName === overlay.leadMonitor

  // Which workspace this screen is showing. Peeking at a tile swaps it without
  // going there.
  readonly property int shownWorkspace: {
    if (overlay.peek > 0 && overlay.peekMonitor === surface.monitorName) return overlay.peek
    return surface.monitor && surface.monitor.activeWorkspace ? surface.monitor.activeWorkspace.id : -1
  }

  // Every window on this screen, whichever desktop it is on. This is what the
  // cards are built from, and it deliberately does not depend on which
  // workspace is being shown: a new array makes the Repeater throw away every
  // delegate and build new ones, and rebuilding a live capture is exactly the
  // hitch the snapshot above exists to avoid. Peeking used to do it on every
  // hover, which is why the strip felt slow and flashed the desktop you were
  // already on while the new captures caught up.
  readonly property var monitorWindows: {
    const out = []
    for (const win of overlay.shot) {
      if (win.monitor !== surface.monitorName) continue
      out.push(win)
    }
    return out
  }

  // The ones the spread is laid out from: this desktop's, or every one of them.
  // Typing is a search, not a filter. Asking "where is that terminal" and being
  // told only about this desktop is the wrong answer to the question -- the
  // window you cannot find is, almost by definition, not the one in front of
  // you. So the moment there is something to search for, every desktop is in
  // scope; clear the text and it narrows back to where you are.
  readonly property bool searching: !overlay.everything && overlay.filter !== ""

  readonly property var windows: {
    if (overlay.everything || surface.searching) return surface.monitorWindows
    const out = []
    for (const win of surface.monitorWindows) {
      if (win.workspace !== surface.shownWorkspace) continue
      out.push(win)
    }
    return out
  }

  // What the filter leaves standing. The card for a window that does not match
  // stays alive but steps out of the spread, so typing does not tear down and
  // rebuild a live capture on every keystroke.
  readonly property var shownWindows: surface.windows.filter(w => overlay.matches(w))

  // Everything on this screen that the filter leaves standing, whichever
  // desktop it is on. What the slots are laid out from.
  readonly property var matching: surface.monitorWindows.filter(w => overlay.matches(w))

  // The strip along the top, the way Mission Control has one: here, a group
  // per display, placed where that display is, each holding its workspaces at
  // the display's own shape.
  readonly property var stripLayout: surface.leading && surface.width > 0
                                     ? Displays.arrange(overlay.displays, surface.width,
                                                        Math.max(120, surface.height * 0.24))
                                     : ({ height: 0, compact: false, groups: [] })
  readonly property var stripTiles: {
    const out = []
    for (const group of surface.stripLayout.groups) {
      for (const tile of group.tiles) out.push(tile)
    }
    return out
  }
  readonly property real stripHeight: surface.leading ? Math.max(96, surface.stripLayout.height) : 24
  readonly property real padding: 32

  /** Which workspace tile is under this point, or null. */
  function tileAtPoint(px, py) {
    if (!surface.leading) return null
    return Displays.tileAt(surface.stripLayout, px, py, 6)
  }

  /** Which display's group is under this point, or "". */
  function monitorAtPoint(px, py) {
    if (!surface.leading) return ""
    const group = Displays.groupAt(surface.stripLayout, px, py)
    return group ? group.name : ""
  }

  /** Which window's card is under this point, ignoring the one being dragged. */
  function cardAtPoint(px, py) {
    for (const win of surface.shownWindows) {
      const slot = surface.slots[win.key]
      if (!slot || win.key === overlay.dragKey) continue
      if (px >= slot.x && px <= slot.x + slot.w && py >= slot.y && py <= slot.y + slot.h) return win.key
    }
    return ""
  }

  readonly property var slots: {
    if (surface.matching.length === 0 || surface.width <= 0) return ({})
    const area = {
      width: surface.width - surface.padding * 2,
      height: surface.height - surface.stripHeight - surface.padding * 2,
    }
    const options = { gap: 26, rowGap: 62, maxScale: 0.78 }

    const byKey = ({})

    // While searching, the matches are one set and get one spread. Peeking lays
    // every desktop into this same area so switching between them is a
    // crossfade -- which is right until two desktops are on screen at once, and
    // then it stacks them on top of each other.
    if (surface.searching) {
      for (const slot of Layout.spread(surface.matching, area, options)) {
        byKey[slot.key] = {
          x: slot.x + surface.padding,
          y: slot.y + surface.stripHeight + surface.padding,
          w: slot.w,
          h: slot.h,
        }
      }
      return byKey
    }

    if (!overlay.everything) {
      // Every desktop is laid out, not just the one on screen, each into the
      // same area. A card is therefore already standing exactly where it will
      // be when you peek at its desktop, so peeking is a cross-fade and
      // nothing moves.
      //
      // That is not only tidier, it is the whole bug: a card that animates
      // into place travels from where the window really is, which crosses the
      // workspace strip, which takes the pointer's hover off the tile you are
      // pointing at, which cancels the peek, which sends the card back — and
      // round it goes. It also means this no longer depends on which desktop
      // is shown, so hovering the strip recomputes no layout at all.
      for (const group of Layout.groupBy(surface.matching, w => w.workspace)) {
        for (const slot of Layout.spread(group.windows, area, options)) {
          byKey[slot.key] = {
            x: slot.x + surface.padding,
            y: slot.y + surface.stripHeight + surface.padding,
            w: slot.w,
            h: slot.h,
          }
        }
      }
      return byKey
    }

    // Every window on this screen, kept in its workspace's own column so the
    // answer to "where is it" is still "on that desktop".
    const groups = Layout.groupBy(surface.shownWindows, w => w.workspace)
    for (const column of Layout.columns(groups, area, options)) {
      for (const slot of column.slots) {
        byKey[slot.key] = {
          x: slot.x + column.x + surface.padding,
          y: slot.y + surface.stripHeight + surface.padding + Layout.LABEL_SPACE,
          w: slot.w,
          h: slot.h,
        }
      }
    }
    return byKey
  }

  readonly property var columnLabels: {
    if (!overlay.everything || surface.shownWindows.length === 0 || surface.width <= 0) return []
    const area = {
      width: surface.width - surface.padding * 2,
      height: surface.height - surface.stripHeight - surface.padding * 2,
    }
    const groups = Layout.groupBy(surface.shownWindows, w => w.workspace)
    return Layout.columns(groups, area, { gap: 26, rowGap: 62, maxScale: 0.78 }).map(column => ({
      key: column.key,
      x: column.x + surface.padding,
      width: column.width,
    }))
  }

  Item {
    id: stage
    anchors.fill: parent
    focus: surface.leading

    Keys.onPressed: function (event) { if (surface.leading) overlay.onKey(event) }

    // The desktop goes away: the windows you are about to see spread out are
    // still sitting there underneath, and two of everything reads as a mess.
    // What replaces them is the wallpaper they were covering, softened — loaded
    // small and drawn large, which is a blur that costs nothing per frame,
    // unlike asking the compositor for one.
    Image {
      anchors.fill: parent
      source: overlay.wallpaperUrl
      visible: overlay.wallpaper !== ""
      opacity: overlay.veil
      fillMode: Image.PreserveAspectCrop
      sourceSize.width: 320
      smooth: true
      asynchronous: true
      cache: true
    }

    Rectangle {
      anchors.fill: parent
      color: "#07070A"
      opacity: (overlay.wallpaper === "" ? 0.93 : 0.74) * overlay.veil
    }

    MouseArea {
      anchors.fill: parent
      onClicked: overlay.dismiss()
    }

    // ------------------------------------------------------------ the strip
    Item {
      id: strip
      width: parent.width
      height: surface.stripHeight
      y: -height * (1 - overlay.veil)
      opacity: overlay.veil
      visible: surface.leading

      // One group per display, where the display is.
      Repeater {
        model: surface.leading ? surface.stripLayout.groups : []

        delegate: Item {
          id: group
          required property var modelData
          // Something is being carried over this display, but not over one of
          // its desktops: it will land on whichever one the display is showing.
          readonly property bool targeted: overlay.dragMonitor === group.modelData.name
                                           && overlay.dragTarget <= 0

          x: group.modelData.x
          y: group.modelData.y
          width: group.modelData.w
          height: group.modelData.h

          Rectangle {
            anchors.fill: parent
            radius: 12
            color: group.targeted ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(1, 1, 1, 0.045)
            border.width: group.targeted ? 2 : 1
            border.color: group.targeted ? "#F2EFE7"
                        : group.modelData.focused ? Qt.rgba(1, 1, 1, 0.3)
                        : Qt.rgba(1, 1, 1, 0.1)
            Behavior on color { ColorAnimation { duration: 120 } }
          }

          // The whole arrangement, small and at true proportions, with this
          // display filled in: which screen these desktops are on, at a glance.
          // Above the tiles normally; beside them, map over name, when the
          // displays are stacked and every pixel of height counts.
          Grid {
            readonly property bool compact: surface.stripLayout.compact
            x: 10
            y: compact ? (group.height - height) / 2 : 7
            columns: compact ? 1 : 2
            spacing: compact ? 5 : 8
            horizontalItemAlignment: Grid.AlignLeft
            verticalItemAlignment: Grid.AlignVCenter

            Item {
              width: group.modelData.mapW
              height: group.modelData.mapH

              Repeater {
                model: group.modelData.map

                delegate: Rectangle {
                  required property var modelData
                  x: modelData.x
                  y: modelData.y
                  width: modelData.w - 1
                  height: modelData.h - 1
                  radius: 2
                  color: modelData.self ? (group.modelData.focused ? Commons.Color.accent : Qt.rgba(1, 1, 1, 0.7))
                                        : "transparent"
                  border.width: 1
                  border.color: modelData.self ? "transparent" : Qt.rgba(1, 1, 1, 0.32)
                }
              }
            }

            Text {
              textFormat: Text.PlainText
              text: group.modelData.name + (group.modelData.rotated ? "  \u21bb" : "")
              color: group.modelData.focused ? "#F2EFE7" : "#8D8880"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.weight: group.modelData.focused ? Font.DemiBold : Font.Normal
            }
          }

          HoverHandler {
            enabled: overlay.active
          }

          TapHandler {
            enabled: overlay.active
            onTapped: overlay.goToMonitor(group.modelData.name)
          }
        }
      }

      Repeater {
        model: surface.leading ? surface.stripTiles : []

        delegate: Item {
          id: space
          required property var modelData
          // The desktop each display is showing; the accent only on the one
          // that has focus, so "where am I" has a single answer.
          readonly property bool shown: space.modelData.active
          readonly property bool focused: space.shown && Hyprland.focusedMonitor
                                          && Hyprland.focusedMonitor.name === space.modelData.monitor
          readonly property bool targeted: overlay.dragTarget === space.modelData.id
          readonly property bool peeked: overlay.peek === space.modelData.id
          readonly property var plan: overlay.plans[space.modelData.id] || []

          x: space.modelData.x
          y: space.modelData.y
          width: space.modelData.w
          height: space.modelData.h

          scale: space.targeted ? 1.12 : (space.peeked ? 1.06 : 1)
          Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

          ClippingRectangle {
            id: tile
            anchors.fill: parent
            radius: 8
            color: "#0B0B0E"

            // Each desktop is a small picture of the desktop: the same
            // wallpaper, with a block where each window sits.
            Image {
              anchors.fill: parent
              source: overlay.wallpaperUrl
              visible: overlay.wallpaper !== ""
              fillMode: Image.PreserveAspectCrop
              sourceSize.width: 200
              smooth: true
              asynchronous: true
              cache: true
              opacity: space.shown || space.peeked ? 0.85 : 0.5
            }

            Rectangle {
              anchors.fill: parent
              color: space.targeted ? Qt.rgba(1, 1, 1, 0.16) : "transparent"
            }

            Repeater {
              model: space.plan

              delegate: Rectangle {
                id: mini
                required property var modelData
                x: mini.modelData.x * tile.width
                y: mini.modelData.y * tile.height
                width: Math.max(3, mini.modelData.w * tile.width)
                height: Math.max(3, mini.modelData.h * tile.height)
                radius: 3
                // Dark enough to read as a window against any wallpaper, rather
                // than a grey square that could be anything.
                color: mini.modelData.active ? Qt.rgba(0.10, 0.10, 0.13, 0.94)
                                             : Qt.rgba(0.07, 0.07, 0.09, 0.84)
                border.width: 1
                border.color: mini.modelData.active ? Qt.rgba(1, 1, 1, 0.34)
                                                    : Qt.rgba(1, 1, 1, 0.16)

                IconImage {
                  anchors.centerIn: parent
                  implicitSize: Math.round(Math.min(18, Math.min(mini.width, mini.height) * 0.62))
                  source: overlay.iconFor(mini.modelData.appId)
                  visible: source !== "" && mini.width > 16 && mini.height > 14
                  opacity: space.shown || space.peeked ? 0.95 : 0.7
                }
              }
            }

            // An untouched workspace says so, instead of looking broken — and
            // the one past the end offers itself.
            Text {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              visible: space.plan.length === 0
              text: space.modelData.fresh ? "\u002b" : "empty"
              color: Qt.rgba(1, 1, 1, space.modelData.fresh ? 0.5 : 0.34)
              font.family: Style.font.family
              font.pixelSize: space.modelData.fresh
                              ? Math.round(Style.font.body * 1.6) : Style.font.caption
            }
          }

          Rectangle {
            anchors.fill: parent
            radius: tile.radius
            color: "transparent"
            border.width: space.targeted || space.shown || space.peeked ? 2 : 1
            border.color: space.targeted ? "#F2EFE7"
                        : space.focused ? Commons.Color.accent
                        : space.shown ? Qt.rgba(1, 1, 1, 0.55)
                        : space.peeked ? Qt.rgba(1, 1, 1, 0.5)
                        : Qt.rgba(1, 1, 1, 0.14)
          }

          // The workspace number: under the tile, or in its corner when the
          // strip is compact and there is no room under it.
          Rectangle {
            visible: surface.stripLayout.compact && !space.modelData.fresh
            x: 5
            y: 5
            width: badge.implicitWidth + 10
            height: badge.implicitHeight + 2
            radius: height / 2
            color: Qt.rgba(0, 0, 0, 0.6)

            Text {
              id: badge
              textFormat: Text.PlainText
              anchors.centerIn: parent
              text: space.modelData.name
              color: space.shown ? "#F2EFE7" : "#B5AFA5"
              font.family: Style.font.family
              font.pixelSize: Math.round(Style.font.caption * 0.9)
              font.weight: space.focused ? Font.DemiBold : Font.Normal
            }
          }

          Text {
            visible: !surface.stripLayout.compact
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.bottom
            anchors.topMargin: 5
            text: space.modelData.name
            color: space.shown ? "#F2EFE7" : "#8D8880"
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.weight: space.focused ? Font.DemiBold : Font.Normal
          }

          HoverHandler {
            enabled: overlay.active && !overlay.everything
            cursorShape: Qt.PointingHandCursor
            onHoveredChanged: overlay.hoverWorkspace(space.modelData.id, space.modelData.monitor, hovered)
          }

          TapHandler {
            enabled: overlay.active
            onTapped: overlay.goToWorkspace(space.modelData.id, space.modelData.monitor)
          }
        }
      }
    }

    // ------------------------------------------------------- column labels
    Repeater {
      model: surface.columnLabels

      delegate: Text {
        required property var modelData
        x: modelData.x
        y: surface.stripHeight + surface.padding
        width: modelData.width
        horizontalAlignment: Text.AlignHCenter
        text: overlay.slotLabel(Number(modelData.key))
        color: Qt.rgba(1, 1, 1, 0.45)
        opacity: overlay.veil
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.weight: Font.DemiBold
      }
    }

    // ------------------------------------------------------------ the windows
    Repeater {
      model: surface.monitorWindows

      delegate: Item {
        id: card
        required property var modelData
        readonly property var slot: surface.slots[card.modelData.key] || null
        // On the desktop being shown, which peeking changes without rebuilding
        // anything: the card is already here, it just fades in.
        readonly property bool here: overlay.everything || surface.searching
                                     || card.modelData.workspace === surface.shownWorkspace
        readonly property bool shown: card.here && overlay.matches(card.modelData)
        readonly property bool hovered: hover.hovered && overlay.active
        readonly property bool picked: card.hovered || overlay.selectedKey === card.modelData.key
        readonly property bool dragging: dragger.active
        readonly property bool landing: overlay.dropOnKey === card.modelData.key
        // Resolved once per card rather than per frame: a desktop-entry search
        // is a directory walk.
        readonly property string icon: overlay.iconFor(card.modelData.appId)

        // The whole animation: where it is, blended with where it goes — plus
        // however far it has been dragged since it was picked up.
        x: (card.slot ? card.modelData.x + (card.slot.x - card.modelData.x) * overlay.t : card.modelData.x)
           + (card.dragging ? dragger.activeTranslation.x : 0)
        y: (card.slot ? card.modelData.y + (card.slot.y - card.modelData.y) * overlay.t : card.modelData.y)
           + (card.dragging ? dragger.activeTranslation.y : 0)
        width: card.slot ? card.modelData.w + (card.slot.w - card.modelData.w) * overlay.t : card.modelData.w
        height: card.slot ? card.modelData.h + (card.slot.h - card.modelData.h) * overlay.t : card.modelData.h

        Behavior on x { enabled: overlay.active && !card.dragging; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on y { enabled: overlay.active && !card.dragging; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on width { enabled: overlay.active && !card.dragging; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on height { enabled: overlay.active && !card.dragging; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        z: card.dragging ? 3 : (card.picked ? 2 : 1)
        // Held, it shrinks the way a thing you have picked up does — and
        // shrinks further over somewhere it would land, so it stops covering
        // what it is about to drop into.
        scale: card.dragging ? (overlay.dragTarget > 0 || overlay.dragMonitor !== "" || overlay.dropOnKey !== "" ? 0.4 : 0.82)
             : (card.picked ? 1.035 : 1)
        opacity: card.shown ? (card.dragging ? 0.94 : 1) : 0
        visible: card.opacity > 0.01
        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 150 } }

        readonly property real radius: 14 * overlay.veil

        ClippingRectangle {
          id: frame
          anchors.fill: parent
          radius: card.radius
          // Under the capture, so a window whose first frame has not arrived
          // yet reads as a tile and not as a hole.
          color: "#101014"

          ScreencopyView {
            id: shot
            anchors.fill: parent
            captureSource: card.modelData.capture
            // Never live, not even for the window under the pointer. A live
            // capture is a texture that changes every frame, and one of those
            // makes the compositor redraw this whole surface sixty times a
            // second — the wallpaper, every tile, every icon — which cost more
            // than all eight captures put together. On the clock instead, they
            // still read as alive and the surface redraws a dozen times a
            // second rather than sixty.
            live: false
          }

          Connections {
            target: overlay
            // Only the cards you can actually see are worth a frame; the rest
            // are kept alive purely so that showing them is instant.
            function onBeatChanged() { if (card.shown) shot.captureFrame() }
          }

          // Coming into view does not wait for the next beat. Without this a
          // card that has just been peeked at shows its placeholder until the
          // clock comes round, which is the blank tile people saw.
          Connections {
            target: card
            function onShownChanged() { if (card.shown) shot.captureFrame() }
          }
        }

        // Hairline at rest, accent ring under the pointer, bright ring for a
        // window something is about to be dropped onto.
        Rectangle {
          anchors.fill: parent
          radius: card.radius
          color: "transparent"
          border.width: card.landing ? 3 : (card.picked ? 3 : 1)
          border.color: card.landing ? "#F2EFE7" : (card.picked ? Commons.Color.accent : Qt.rgba(1, 1, 1, 0.14))
          opacity: overlay.veil
        }

        HoverHandler {
          id: hover
          enabled: overlay.active && card.shown
          cursorShape: card.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
          onHoveredChanged: if (hover.hovered) overlay.selectedKey = card.modelData.key
        }

        TapHandler {
          enabled: overlay.active && card.shown
          acceptedButtons: Qt.LeftButton | Qt.MiddleButton
          onTapped: function (point, button) {
            if (button === Qt.MiddleButton) overlay.closeWindow(card.modelData.key)
            else overlay.focusWindow(card.modelData.key)
          }
        }

        // Pick a window up: drop it on a workspace to send it there, or on
        // another window to trade places with it.
        DragHandler {
          id: dragger
          enabled: overlay.active && card.shown
          target: null

          onActiveChanged: {
            if (dragger.active) {
              overlay.dragKey = card.modelData.key
              overlay.selectedKey = card.modelData.key
            } else {
              overlay.drop(card.modelData.key)
              overlay.dragKey = ""
            }
          }

          onCentroidChanged: {
            if (!dragger.active) return
            const at = dragger.centroid.scenePosition
            // Off the edge of this screen: the button keeps the pointer
            // reporting here, past the edge, so find which screen that is.
            if (at.x < 0 || at.y < 0 || at.x >= surface.width || at.y >= surface.height) {
              const other = surface.monitor
                            ? Displays.monitorAt(overlay.displays, surface.monitor.x + at.x, surface.monitor.y + at.y)
                            : ""
              overlay.aimDrag(-1, other !== surface.monitorName ? other : "", "", other !== "")
              return
            }
            const tile = surface.tileAtPoint(at.x, at.y)
            const display = tile ? tile.monitor : surface.monitorAtPoint(at.x, at.y)
            overlay.aimDrag(tile ? tile.id : -1, display, surface.cardAtPoint(at.x, at.y))
          }
        }

        // Close it from here, rather than going there to close it.
        Rectangle {
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: 8
          width: 26
          height: 26
          radius: 13
          color: shut.hovered ? "#D2604F" : Qt.rgba(0, 0, 0, 0.62)
          border.width: 1
          border.color: Qt.rgba(1, 1, 1, 0.22)
          visible: overlay.active && card.picked && !card.dragging
          opacity: visible ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: 110 } }

          Text {
            // Window titles are somebody else's string: a browser tab can put
            // anything in one. Rendered literally, never interpreted as markup.
            textFormat: Text.PlainText
            anchors.centerIn: parent
            text: "×"
            color: "#F4F1E9"
            font.family: Style.font.family
            font.pixelSize: Math.round(Style.font.body * 1.1)
          }

          HoverHandler { id: shut }

          TapHandler {
            onTapped: overlay.closeWindow(card.modelData.key)
          }
        }

        // The name of the window, under it, the way a caption sits under a
        // photograph — with the app's own icon, because at thumbnail size the
        // icon is what you recognise before you have read anything.
        Rectangle {
          anchors.horizontalCenter: parent.horizontalCenter
          anchors.top: parent.bottom
          anchors.topMargin: 10
          width: Math.min(caption.implicitWidth + 20, parent.width)
          height: caption.implicitHeight + 10
          radius: height / 2
          color: card.picked ? Qt.rgba(0, 0, 0, 0.78) : Qt.rgba(0, 0, 0, 0.5)
          opacity: overlay.active ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: 120 } }

          Row {
            id: caption
            anchors.centerIn: parent
            spacing: 7

            IconImage {
              anchors.verticalCenter: parent.verticalCenter
              implicitSize: Math.round(Style.font.caption * 1.35)
              source: card.icon
              visible: card.icon !== ""
            }

            // Which desktop a match came from, shown only when that is news:
            // while searching, and only for a window that is not on the one you
            // are already looking at.
            Rectangle {
              anchors.verticalCenter: parent.verticalCenter
              visible: surface.searching
                       && card.modelData.workspace !== surface.shownWorkspace
              implicitWidth: elsewhere.implicitWidth + 12
              implicitHeight: elsewhere.implicitHeight + 4
              radius: 4
              color: Qt.rgba(1, 1, 1, 0.14)

              Text {
                id: elsewhere
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: overlay.slotLabel(card.modelData.workspace)
                color: "#F7F4EC"
                font.family: Style.font.family
                font.pixelSize: Math.round(Style.font.caption * 0.9)
                font.weight: Font.DemiBold
              }
            }

            Text {
              // Window titles are somebody else's string: a browser tab can put
              // anything in one. Rendered literally, never interpreted as markup.
              textFormat: Text.PlainText
              anchors.verticalCenter: parent.verticalCenter
              width: Math.min(implicitWidth, card.width - 40)
              text: card.modelData.title
              elide: Text.ElideRight
              color: card.picked ? "#F7F4EC" : "#C9C3B9"
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
          }
        }
      }
    }

    // ------------------------------------------------------ dropping here
    // A window carried over from another screen cannot be drawn crossing onto
    // this one (each screen is its own surface), so this screen answers
    // instead: it lights up and says what letting go will do.
    Rectangle {
      anchors.fill: parent
      anchors.margins: 10
      radius: 18
      color: Qt.rgba(1, 1, 1, 0.06)
      border.width: 3
      border.color: Commons.Color.accent
      visible: overlay.active && overlay.dragAcross && overlay.dragMonitor === surface.monitorName
      z: 10

      Rectangle {
        anchors.centerIn: parent
        width: across.implicitWidth + 40
        height: across.implicitHeight + 22
        radius: height / 2
        color: Qt.rgba(0, 0, 0, 0.72)

        Text {
          id: across
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: "Drop to move here"
          color: "#F2EFE7"
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
      }
    }

    // ----------------------------------------------------------- the filter
    // Only ever on the screen you are typing at, and only once you have typed.
    Rectangle {
      anchors.horizontalCenter: parent.horizontalCenter
      y: surface.stripHeight + 14
      visible: surface.leading && overlay.filter !== ""
      width: query.implicitWidth + 34
      height: query.implicitHeight + 20
      radius: height / 2
      color: Qt.rgba(0, 0, 0, 0.72)
      border.width: 1
      border.color: Qt.rgba(1, 1, 1, 0.16)
      opacity: overlay.veil

      Text {
        // Window titles are somebody else's string: a browser tab can put
        // anything in one. Rendered literally, never interpreted as markup.
        textFormat: Text.PlainText
        id: query
        anchors.centerIn: parent
        text: overlay.filter + "   " + surface.shownWindows.length
              + (surface.shownWindows.length === 1 ? " window" : " windows")
        color: surface.shownWindows.length === 0 ? "#D2604F" : "#F2EFE7"
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }
  }
}
