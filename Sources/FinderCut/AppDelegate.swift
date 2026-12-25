import AppKit
import ApplicationServices
import ServiceManagement

/// Marque nos événements clavier synthétiques pour que notre propre event tap
/// les laisse passer sans les interpréter.
private let syntheticMarker: Int64 = 0x46435554 // "FCUT"

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private struct CutState {
        let changeCount: Int
        let urls: [URL]
    }

    /// Codes clavier virtuels (indépendants de la disposition AZERTY/QWERTY).
    private enum KeyCode {
        static let x: CGKeyCode = 7
        static let c: CGKeyCode = 8
        static let v: CGKeyCode = 9
    }

    private enum DefaultsKey {
        static let enabled = "enabled"
    }

    private let defaults = UserDefaults.standard
    private let textInputRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    private var statusItem: NSStatusItem!
    private var statusMenu: NSMenu!
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var cutState: CutState?
    private var suppressedKeyUps = Set<CGKeyCode>()
    private var cutGeneration = 0
    private var permissionTimer: Timer?
    private var isEnabled = true

    // MARK: - Cycle de vie

    func applicationDidFinishLaunching(_ notification: Notification) {
        if defaults.object(forKey: DefaultsKey.enabled) == nil {
            defaults.set(true, forKey: DefaultsKey.enabled)
        }
        isEnabled = defaults.bool(forKey: DefaultsKey.enabled)

        setUpStatusItem()
        startPermissionTimer()

        if AXIsProcessTrusted() {
            installEventTap()
        } else {
            promptForAccessibility()
        }
        updateStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionTimer?.invalidate()
        removeEventTap()
    }

    // MARK: - Barre des menus

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = Self.scissorsImage()
            button.imagePosition = .imageLeading
            button.toolTip = "FinderCut — ⌘X coupe, ⌘V déplace dans le Finder"
        }
        statusMenu = NSMenu()
        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        statusItem.menu = statusMenu
    }

    private static func scissorsImage() -> NSImage? {
        let image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "FinderCut")
        image?.isTemplate = true
        return image
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let cut = validCutState()
        if cut == nil, cutState != nil {
            cutState = nil
        }

        button.image = Self.scissorsImage()
        button.title = cut.map { " \($0.urls.count)" } ?? ""

        if let cut {
            let label = cut.urls.count == 1 ? "1 élément coupé" : "\(cut.urls.count) éléments coupés"
            button.toolTip = "\(label) — ⌘V dans le Finder pour déplacer"
        } else if !isEnabled {
            button.toolTip = "FinderCut est désactivé"
        } else if !AXIsProcessTrusted() {
            button.toolTip = "FinderCut : autorisation « Accessibilité » requise"
        } else {
            button.toolTip = "FinderCut — ⌘X coupe, ⌘V déplace dans le Finder"
        }
        button.appearsDisabled = !isEnabled || !AXIsProcessTrusted()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        addInfoItem(to: menu, title: statusLine())
        if isEnabled, AXIsProcessTrusted(), validCutState() != nil {
            addActionItem(to: menu, title: "Annuler la coupe", action: #selector(cancelCut), keyEquivalent: "")
        }
        menu.addItem(.separator())

        let enableItem = addActionItem(to: menu, title: "Activer FinderCut", action: #selector(toggleEnabled), keyEquivalent: "")
        enableItem.state = isEnabled ? .on : .off

        let loginItem = addActionItem(to: menu, title: "Ouvrir au démarrage", action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.state = loginItemIsEnabled ? .on : .off

        if !AXIsProcessTrusted() {
            menu.addItem(.separator())
            addActionItem(to: menu, title: "Ouvrir les Réglages Système (Accessibilité)…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        }

        menu.addItem(.separator())
        addActionItem(to: menu, title: "Mode d'emploi…", action: #selector(showHelp), keyEquivalent: "")
        addActionItem(to: menu, title: "Quitter FinderCut", action: #selector(quit), keyEquivalent: "q")
    }

    private func statusLine() -> String {
        if !isEnabled { return "FinderCut est désactivé" }
        guard AXIsProcessTrusted() else { return "Autorisation « Accessibilité » requise" }
        guard let cut = validCutState() else { return "Prêt : ⌘X coupe, ⌘V déplace dans le Finder" }
        let label = cut.urls.count == 1 ? "1 élément coupé" : "\(cut.urls.count) éléments coupés"
        return "\(label) — ⌘V dans le Finder pour déplacer"
    }

    private func addInfoItem(to menu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    @discardableResult
    private func addActionItem(to menu: NSMenu, title: String, action: Selector, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.isEnabled = true
        menu.addItem(item)
        return item
    }

    private var loginItemIsEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    // MARK: - Actions du menu

    @objc private func cancelCut() {
        guard let cut = validCutState() else {
            cutState = nil
            updateStatusItem()
            return
        }
        cutGeneration += 1
        cutState = nil
        let pasteboard = NSPasteboard.general
        if pasteboard.changeCount == cut.changeCount {
            pasteboard.clearContents()
        }
        updateStatusItem()
    }

    @objc private func toggleEnabled() {
        isEnabled.toggle()
        defaults.set(isEnabled, forKey: DefaultsKey.enabled)
        if isEnabled {
            refreshPermissionState()
        } else {
            cancelCut()
            removeEventTap()
        }
        updateStatusItem()
    }

    @objc private func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert(
                title: "Ouverture au démarrage impossible",
                message: "\(error.localizedDescription)\n\nVous pouvez ajouter FinderCut manuellement dans Réglages Système › Général › Éléments d'ouverture et d'extension."
            )
        }
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func showHelp() {
        showAlert(
            title: "FinderCut — couper et coller comme sur Windows",
            message: """
            Dans le Finder :
            1. Sélectionnez un ou plusieurs fichiers puis appuyez sur ⌘X. Leur nombre s'affiche dans la barre des menus.
            2. Ouvrez le dossier de destination puis appuyez sur ⌘V : les fichiers y sont déplacés. Si un fichier du même nom existe déjà, le Finder vous demande quoi faire.

            ⌘C puis ⌘V continue de copier normalement, et ⌘X / ⌘V gardent leur rôle habituel dans les champs de texte.

            Autorisation nécessaire : Réglages Système › Confidentialité et sécurité › Accessibilité (activez FinderCut).

            Limite : contrairement à Windows, les icônes des fichiers coupés ne sont pas grisées dans le Finder ; le compteur de la barre des menus indique la coupe en cours.
            """
        )
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func showAlert(title: String, message: String) {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - Autorisation Accessibilité

    private func promptForAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private func startPermissionTimer() {
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshPermissionState()
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func refreshPermissionState() {
        let trusted = AXIsProcessTrusted()
        if isEnabled && trusted && eventTap == nil {
            installEventTap()
        } else if (!isEnabled || !trusted) && eventTap != nil {
            removeEventTap()
        }
        updateStatusItem()
    }

    // MARK: - Event tap clavier

    private func installEventTap() {
        guard eventTap == nil else { return }
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { proxy, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
            return delegate.handleTapEvent(proxy: proxy, type: type, event: event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            NSLog("FinderCut : impossible de créer l'event tap (autorisation Accessibilité ?)")
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
    }

    private func removeEventTap() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private func handleTapEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let passThrough = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return passThrough
        }

        guard type == .keyDown || type == .keyUp else { return passThrough }
        if event.getIntegerValueField(.eventSourceUserData) == syntheticMarker { return passThrough }
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))

        if type == .keyUp {
            if suppressedKeyUps.remove(keyCode) != nil { return nil }
            return passThrough
        }

        guard isEnabled else { return passThrough }
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else {
            return passThrough
        }

        let relevantModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        guard event.flags.intersection(relevantModifiers) == .maskCommand else { return passThrough }

        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        switch keyCode {
        case KeyCode.x:
            if isTextInputFocused() { return passThrough }
            if isRepeat { return nil }
            suppressedKeyUps.insert(keyCode)
            startCut()
            return nil

        case KeyCode.v:
            guard validCutState() != nil else {
                if cutState != nil {
                    cutState = nil
                    updateStatusItem()
                }
                return passThrough
            }
            if isTextInputFocused() { return passThrough }
            if isRepeat { return nil }
            suppressedKeyUps.insert(keyCode)
            performMovePaste()
            return nil

        default:
            return passThrough
        }
    }

    /// Vrai si le focus clavier est dans un champ de texte (renommage, recherche,
    /// Spotlight, etc.) : dans ce cas ⌘X / ⌘V doivent garder leur rôle normal.
    private func isTextInputFocused() -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedValue) == .success,
              let focusedValue,
              CFGetTypeID(focusedValue) == AXUIElementGetTypeID() else {
            return false
        }
        let element = focusedValue as! AXUIElement
        var roleValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue) == .success,
              let role = roleValue as? String else {
            return false
        }
        return textInputRoles.contains(role)
    }

    // MARK: - Logique couper / déplacer

    private func validCutState() -> CutState? {
        guard let cut = cutState else { return nil }
        return cut.changeCount == NSPasteboard.general.changeCount ? cut : nil
    }

    /// Simule ⌘C dans le Finder puis mémorise les fichiers copiés dans le
    /// presse-papiers comme étant « coupés ».
    private func startCut() {
        cutGeneration += 1
        let generation = cutGeneration
        let initialChangeCount = NSPasteboard.general.changeCount
        postSyntheticKey(KeyCode.c, flags: .maskCommand)

        waitForPasteboardChange(since: initialChangeCount, attemptsLeft: 50) { [weak self] changed in
            guard let self, self.cutGeneration == generation, changed else { return }
            let board = NSPasteboard.general
            let changeCount = board.changeCount
            let urls = Self.fileURLs(on: board)
            self.cutState = urls.isEmpty ? nil : CutState(changeCount: changeCount, urls: urls)
            self.updateStatusItem()
        }
    }

    private func waitForPasteboardChange(since initialChangeCount: Int, attemptsLeft: Int, completion: @escaping (Bool) -> Void) {
        if NSPasteboard.general.changeCount != initialChangeCount {
            completion(true)
            return
        }
        guard attemptsLeft > 0 else {
            completion(false)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            self?.waitForPasteboardChange(since: initialChangeCount, attemptsLeft: attemptsLeft - 1, completion: completion)
        }
    }

    private static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        return urls.filter(\.isFileURL)
    }

    /// Transforme ⌘V en ⌘⌥V (déplacement natif du Finder) si une coupe est active.
    private func performMovePaste() {
        guard validCutState() != nil else { return }
        let pasteboard = NSPasteboard.general
        let changeCountAtMove = pasteboard.changeCount

        cutGeneration += 1
        cutState = nil
        updateStatusItem()

        postSyntheticKey(KeyCode.v, flags: [.maskCommand, .maskAlternate])

        // Comme sur Windows, la coupe est consommée : on vide le presse-papiers
        // une fois que le Finder a lancé le déplacement.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            if NSPasteboard.general.changeCount == changeCountAtMove {
                NSPasteboard.general.clearContents()
            }
        }
    }

    private func postSyntheticKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: isDown) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            event.post(tap: .cghidEventTap)
        }
    }
}
