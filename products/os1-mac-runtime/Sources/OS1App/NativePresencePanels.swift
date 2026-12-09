import AppKit
import Carbon.HIToolbox
import SwiftUI

enum NativePresenceMode: String, CaseIterable {
    case transparent
    case window
}

enum NativePresenceCorner: String, CaseIterable {
    case bottomRight, bottomLeft, topRight, topLeft

    var label: String {
        switch self {
        case .bottomRight: "Bottom Right"
        case .bottomLeft: "Bottom Left"
        case .topRight: "Top Right"
        case .topLeft: "Top Left"
        }
    }

    fileprivate var isOnTop: Bool { self == .topRight || self == .topLeft }
    fileprivate var isOnRight: Bool { self == .bottomRight || self == .topRight }
}

/// Presentation preferences are independent of any session, submission or backend state.
@MainActor
final class NativePresencePanels: ObservableObject {
    enum ShortcutStatus: Equatable {
        case notRegistered
        case registered
        case unavailable(OSStatus)
    }

    private enum Key {
        static let mode = "os1.nativePresence.mode"
        static let expanded = "os1.nativePresence.expanded"
        static let feedVisible = "os1.nativePresence.feedVisible"
        static let opacity = "os1.nativePresence.opacity"
        static let corner = "os1.nativePresence.corner"
    }

    static let opacityRange: ClosedRange<Double> = 0.28...0.90
    static let defaultOpacity = 0.55
    static let shortcutLabel = "⌃⌘O"

    @Published private(set) var mode: NativePresenceMode
    @Published var corner: NativePresenceCorner {
        didSet {
            guard oldValue != corner else { return }
            defaults.set(corner.rawValue, forKey: Key.corner)
            reconcile()
        }
    }
    @Published var expanded: Bool {
        didSet {
            guard oldValue != expanded else { return }
            defaults.set(expanded, forKey: Key.expanded)
            reconcile()
        }
    }
    @Published var feedVisible: Bool {
        didSet {
            guard oldValue != feedVisible else { return }
            defaults.set(feedVisible, forKey: Key.feedVisible)
            reconcile()
        }
    }
    /// The view uses this value for its backing surface, not its text/buttons.
    var opacity: Double {
        get { surfaceOpacity }
        set {
            let value = Self.validOpacity(newValue)
            guard value != surfaceOpacity else { return }
            surfaceOpacity = value
            defaults.set(value, forKey: Key.opacity)
        }
    }

    @Published private var surfaceOpacity: Double
    @Published private(set) var shortcutStatus: ShortcutStatus = .notRegistered
    @Published private(set) var commandFocusRequest: UInt64 = 0

    private let defaults: UserDefaults
    private let enablesGlobalShortcut: Bool
    private let appObservations = NativePresenceObservations()
    private let windowObservations = NativePresenceObservations()
    private var shortcut: NativePresenceHotKey?
    private var standardWindow: NSWindow?
    private var reopenStandardWindow: (@MainActor () -> Void)?
    private var windowReopenPending = false
    private var islands: NativePresenceIslands?
    private var displayID: UInt32?
    private var pendingTransparentAfterFullScreen = false

    init(defaults: UserDefaults = .standard, enablesGlobalShortcut: Bool = true) {
        self.defaults = defaults
        self.enablesGlobalShortcut = enablesGlobalShortcut
        mode = defaults.string(forKey: Key.mode).flatMap(NativePresenceMode.init(rawValue:)) ?? .transparent
        corner = defaults.string(forKey: Key.corner).flatMap(NativePresenceCorner.init(rawValue:)) ?? .bottomRight
        expanded = defaults.object(forKey: Key.expanded) as? Bool ?? true
        feedVisible = defaults.object(forKey: Key.feedVisible) as? Bool ?? true
        surfaceOpacity = Self.validOpacity(defaults.object(forKey: Key.opacity) as? Double ?? Self.defaultOpacity)
    }

    private static func validOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return defaultOpacity }
        return min(opacityRange.upperBound, max(opacityRange.lowerBound, value))
    }

    /// The scene supplies its public SwiftUI open-window action. Only an
    /// explicit Window-mode request may call it; observation never opens windows.
    func setWindowReopener(_ reopen: @escaping @MainActor () -> Void) {
        reopenStandardWindow = reopen
    }

    /// SwiftUI retains ownership of the ordinary window's contents and scene.
    /// Mode switches order this exact window out/front; they do not close it.
    func bind(window: NSWindow) {
        guard standardWindow !== window else { return }
        let explicitlyReopened = windowReopenPending
        windowReopenPending = false
        standardWindow = window
        windowObservations.reset()
        windowObservations.observe(NSWindow.didBecomeKeyNotification, object: window) { [weak self] in
            self?.reconcileAfterWindowEvent()
        }
        windowObservations.observe(NSWindow.didEndSheetNotification, object: window) { [weak self] in
            self?.reconcileAfterWindowEvent()
        }
        windowObservations.observe(NSWindow.didDeminiaturizeNotification, object: window) { [weak self] in
            self?.reconcileAfterWindowEvent()
        }
        windowObservations.observe(NSWindow.didExitFullScreenNotification, object: window) { [weak self] in
            guard let self else { return }
            if self.pendingTransparentAfterFullScreen {
                self.pendingTransparentAfterFullScreen = false
                self.setMode(.transparent)
            }
            self.reconcileAfterWindowEvent()
        }
        windowObservations.observe(NSWindow.willCloseNotification, object: window) { [weak self] in
            guard let self else { return }
            self.standardWindow = nil
            self.pendingTransparentAfterFullScreen = false
            self.windowObservations.reset()
        }
        if displayID == nil { displayID = window.screen.flatMap(Self.screenID) }
        // The SwiftUI scene may order its window front later in this pass.
        // Reconcile after the window event, not from inside scene construction.
        if explicitlyReopened {
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.standardWindow === window else { return }
                if self.mode == .window { self.showStandardWindow() }
                else { self.reconcile() }
            }
        } else {
            reconcileAfterWindowEvent()
        }
    }

    /// Mount once. Hosted roots observe the app-owned models supplied by the
    /// caller, and remain mounted as their native windows show/hide.
    func install(
        brand: AnyView, commands: AnyView, feed: AnyView,
        collapsedBrandSize: CGSize = CGSize(width: 56, height: 56),
        commandSize: CGSize = CGSize(width: 428, height: 110),
        feedSize: CGSize = CGSize(width: 330, height: 380)
    ) {
        guard islands == nil else { return }
        islands = NativePresenceIslands(brand: brand, commands: commands, feed: feed, sizes:
            .init(collapsedBrand: collapsedBrandSize, command: commandSize, feed: feedSize))
        appObservations.observe(NSApplication.didChangeScreenParametersNotification, object: nil) { [weak self] in
            self?.reconcile()
        }
        appObservations.observe(NSApplication.didBecomeActiveNotification, object: nil) { [weak self] in
            self?.reconcileAfterWindowEvent()
        }
        appObservations.observe(NSApplication.didUnhideNotification, object: nil) { [weak self] in
            self?.reconcileAfterWindowEvent()
        }
        if enablesGlobalShortcut {
            let (registration, status) = NativePresenceHotKey.install(for: self)
            shortcut = registration
            shortcutStatus = status
        }
        reconcileAfterWindowEvent()
    }

    /// Stop this presentation instance without modifying its saved settings.
    func uninstall() {
        islands?.orderOut()
        islands = nil
        shortcut = nil
        shortcutStatus = .notRegistered
        appObservations.reset()
        windowObservations.reset()
        standardWindow = nil
        reopenStandardWindow = nil
        windowReopenPending = false
        pendingTransparentAfterFullScreen = false
    }

    func setMode(_ next: NativePresenceMode) {
        // The same window must exit its native full-screen Space before it can
        // be ordered out. Don't claim the mode switch before AppKit confirms.
        if next == .transparent, let standardWindow,
           standardWindow.styleMask.contains(.fullScreen) {
            pendingTransparentAfterFullScreen = true
            standardWindow.toggleFullScreen(nil)
            return
        }
        pendingTransparentAfterFullScreen = false
        if next != mode {
            if next == .transparent { displayID = standardWindow?.screen.flatMap(Self.screenID) }
            mode = next
            defaults.set(next.rawValue, forKey: Key.mode)
        }
        if next == .window {
            showStandardWindow()
        } else {
            NSApp.unhideWithoutActivation()
            reconcile()
        }
    }

    func toggleExpanded() { expanded.toggle() }
    func toggleFeed() { feedVisible.toggle() }

    /// Explicit keyboard action may focus the command input; passive windows
    /// and store/animation updates never request app activation or key focus.
    func revealCommand() {
        if mode == .window {
            showStandardWindow()
        } else {
            if let screen = Self.pointerScreen { displayID = Self.screenID(screen) }
            NSApp.unhideWithoutActivation()
            expanded = true
            reconcile()
            if let command = islands?.command, command.isVisible {
                command.makeKeyAndOrderFront(nil)
            }
        }
        commandFocusRequest &+= 1
    }

    private func showStandardWindow() {
        guard let standardWindow else {
            guard !windowReopenPending, let reopenStandardWindow else { return }
            windowReopenPending = true
            reopenStandardWindow()
            return
        }
        if standardWindow.isMiniaturized { standardWindow.deminiaturize(nil) }
        NSApp.unhideWithoutActivation()
        if #available(macOS 14.0, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        standardWindow.makeKeyAndOrderFront(nil)
        // The fallback islands remain visible until AppKit presents the
        // replacement, including when deminiaturization is asynchronous.
        if standardWindow.isVisible { islands?.orderOut() }
    }

    private func reconcileAfterWindowEvent() {
        DispatchQueue.main.async { [weak self] in self?.reconcile() }
    }

    private func reconcile() {
        guard let islands else { return }
        guard !NSApp.isHidden else {
            islands.orderOut()
            return
        }
        if mode == .window {
            if standardWindow?.isVisible == true { islands.orderOut() }
            return
        }
        guard let screen = activeScreen else { return }
        if let standardWindow {
            // Do not detach a sheet or strand a full-screen Space.
            if standardWindow.attachedSheet != nil { return }
            if standardWindow.styleMask.contains(.fullScreen) {
                // A restored native full-screen window remains an ordinary
                // window until the user exits its native Space.
                return
            }
        }

        displayID = Self.screenID(screen)
        let frames = NativePresenceLayout.frames(in: screen.visibleFrame, sizes: islands.sizes,
                                                expanded: expanded, feedVisible: feedVisible, corner: corner)
        // The expanded command panel owns its O mark; the separate mark is
        // only the explicitly collapsed surface. Order in before ordering out
        // so neither a mode switch nor a collapse blanks the desktop presence.
        let primary = expanded ? islands.command : islands.brand
        guard let frame = expanded ? frames.command : frames.brand else { return }
        islands.place(primary, in: frame)
        guard primary.isVisible else { return }
        islands.place(expanded ? islands.brand : islands.command, in: nil)
        islands.place(islands.feed, in: frames.feed)
        if let standardWindow, standardWindow.isVisible { standardWindow.orderOut(nil) }
    }

    private var activeScreen: NSScreen? {
        if let displayID, let matching = NSScreen.screens.first(where: { Self.screenID($0) == displayID }) {
            return matching
        }
        return Self.pointerScreen ?? standardWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static var pointerScreen: NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
    }

    private static func screenID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

enum NativePresenceLayout {
    struct Sizes {
        let collapsedBrand: CGSize
        let command: CGSize
        let feed: CGSize
    }
    struct Frames {
        let brand: CGRect?
        let command: CGRect?
        let feed: CGRect?
    }

    /// Rectangles, not a desktop-size hit-test view: when an island is not
    /// present, there is no native window at its previous pointer position.
    static func frames(in visible: CGRect, sizes: Sizes, expanded: Bool, feedVisible: Bool,
                       corner: NativePresenceCorner) -> Frames {
        guard visible.width > 0, visible.height > 0, !visible.isInfinite,
              [visible.minX, visible.maxX, visible.minY, visible.maxY].allSatisfy(\.isFinite) else {
            return .init(brand: nil, command: nil, feed: nil)
        }
        let work = visible.insetBy(dx: min(14, visible.width / 8), dy: min(14, visible.height / 8))
        let gap: CGFloat = 12
        let primarySize = expanded ? sizes.command : sizes.collapsedBrand
        let width = fitted(primarySize.width, to: work.width)
        let height = fitted(primarySize.height, to: work.height)
        let primary = CGRect(x: corner.isOnRight ? work.maxX - width : work.minX,
                             y: corner.isOnTop ? work.maxY - height : work.minY,
                             width: width, height: height)
        guard expanded else { return .init(brand: nonEmpty(primary), command: nil, feed: nil) }
        let command = nonEmpty(primary)
        guard feedVisible, let command else { return .init(brand: nil, command: command, feed: nil) }

        let feedWidth = fitted(sizes.feed.width, to: work.width)
        // Keep history on the left and near the top. If its column intersects
        // the input, only shrink history: the command keeps its exact corner.
        let sharesColumn = work.minX + feedWidth + gap > command.minX
        let contentTop = sharesColumn && corner.isOnTop ? command.minY - gap : work.maxY
        let contentBottom = sharesColumn && !corner.isOnTop ? command.maxY + gap : work.minY
        let feedHeight = fitted(sizes.feed.height, to: max(0, contentTop - contentBottom))
        // Don't leave a sliver of the optional feed covering underlying apps.
        let feed = feedWidth >= 120 && feedHeight >= 96
            ? CGRect(x: work.minX, y: contentTop - feedHeight, width: feedWidth, height: feedHeight) : nil
        return .init(brand: nil, command: command, feed: feed)
    }

    private static func fitted(_ size: CGFloat, to limit: CGFloat) -> CGFloat {
        size.isFinite ? min(limit, max(0, size)) : 0
    }

    private static func nonEmpty(_ rect: CGRect) -> CGRect? { rect.isEmpty ? nil : rect }
}

@MainActor
private final class NativePresenceIsland: NSPanel {
    private let acceptsKeyboardFocus: Bool
    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { acceptsKeyboardFocus }

    init(title: String, identifier: String, content: AnyView, acceptsKeyboardFocus: Bool = false) {
        self.acceptsKeyboardFocus = acceptsKeyboardFocus
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.title = title
        self.identifier = NSUserInterfaceItemIdentifier(identifier)
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
        let hosting = NativePresenceHostingView(rootView: content)
        hosting.sizingOptions = []
        contentView = hosting
    }
}

@MainActor
private final class NativePresenceHostingView: NSHostingView<AnyView> {
    // An explicit click on an island should work even when another app was
    // active; the nonactivating NSPanel still governs app activation.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class NativePresenceIslands {
    let brand: NativePresenceIsland
    let command: NativePresenceIsland
    let feed: NativePresenceIsland
    let sizes: NativePresenceLayout.Sizes

    init(brand: AnyView, commands: AnyView, feed: AnyView, sizes: NativePresenceLayout.Sizes) {
        self.sizes = sizes
        self.brand = NativePresenceIsland(title: "OS-1 Presence", identifier: "os1.presence.brand", content: brand)
        command = NativePresenceIsland(title: "OS-1 Command", identifier: "os1.presence.command", content: commands,
                                       acceptsKeyboardFocus: true)
        self.feed = NativePresenceIsland(title: "OS-1 Feed", identifier: "os1.presence.feed", content: feed)
    }

    func place(_ panel: NSPanel, in frame: CGRect?) {
        guard let frame else {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func orderOut() {
        for island in [command, feed, brand] where island.isVisible { island.orderOut(nil) }
    }
}

private final class NativePresenceObservations {
    private var tokens: [NSObjectProtocol] = []

    @MainActor
    func observe(_ name: Notification.Name, object: AnyObject?, action: @escaping @MainActor @Sendable () -> Void) {
        tokens.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        })
    }

    @MainActor
    func reset() {
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens.removeAll()
    }

    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
}

private let nativePresenceHotKeySignature: OSType = 0x4F533150 // OS1P
private let nativePresenceHotKeyIdentifier: UInt32 = 1

private final class NativePresenceHotKey {
    private let handler: EventHandlerRef
    private let key: EventHotKeyRef

    private init(handler: EventHandlerRef, key: EventHotKeyRef) {
        self.handler = handler
        self.key = key
    }

    deinit {
        UnregisterEventHotKey(key)
        RemoveEventHandler(handler)
    }

    /// Registers just one explicit chord. No keyboard monitor, capture, event
    /// tap, accessibility grant, sandbox-policy or other system change.
    @MainActor
    static func install(for target: NativePresencePanels) -> (NativePresenceHotKey?, NativePresencePanels.ShortcutStatus) {
        let application = GetApplicationEventTarget()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var handler: EventHandlerRef?
        let installStatus = InstallEventHandler(application, { _, event, data in
            guard let event, let data, Thread.isMainThread else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard status == noErr, identifier.signature == nativePresenceHotKeySignature,
                  identifier.id == nativePresenceHotKeyIdentifier else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<NativePresencePanels>.fromOpaque(data).takeUnretainedValue()
            MainActor.assumeIsolated { owner.revealCommand() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(target).toOpaque(), &handler)
        guard installStatus == noErr, let handler else {
            return (nil, .unavailable(installStatus == noErr ? OSStatus(eventNotHandledErr) : installStatus))
        }

        var key: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_O), UInt32(controlKey | cmdKey),
            EventHotKeyID(signature: nativePresenceHotKeySignature, id: nativePresenceHotKeyIdentifier), application, 0, &key)
        guard status == noErr, let key else {
            RemoveEventHandler(handler)
            return (nil, .unavailable(status == noErr ? OSStatus(eventNotHandledErr) : status))
        }
        return (NativePresenceHotKey(handler: handler, key: key), .registered)
    }
}

/// Bind only the SwiftUI scene that owns the standard OS-1 window.
@MainActor
struct NativePresenceWindowAnchor: NSViewRepresentable {
    let presence: NativePresencePanels

    func makeNSView(context: Context) -> WindowProbe {
        let probe = WindowProbe()
        probe.presence = presence
        return probe
    }

    func updateNSView(_ nsView: WindowProbe, context: Context) {
        nsView.presence = presence
        nsView.bind()
    }

    final class WindowProbe: NSView {
        weak var presence: NativePresencePanels?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            bind()
        }

        func bind() {
            guard let window else { return }
            presence?.bind(window: window)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
