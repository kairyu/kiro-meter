import AppKit

// Docs helper: render the README demo frames and icon (see scripts/render-demo.sh).
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--render-demo" {
    MainActor.assumeIsolated {
        do {
            try Demo.render(to: URL(fileURLWithPath: CommandLine.arguments[2]))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("render-demo failed: \(error)\n".utf8))
            exit(1)
        }
    }
}

// Design helper: one PNG with the app icon sizes and every menu-bar icon state, for
// reviewing icon changes (see Demo.renderIconSheet).
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--render-icon-sheet" {
    MainActor.assumeIsolated {
        do {
            try Demo.renderIconSheet(to: URL(fileURLWithPath: CommandLine.arguments[2]))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("render-icon-sheet failed: \(error)\n".utf8))
            exit(1)
        }
    }
}

// Build-time helper for scripts/bundle.sh: write the app icon PNGs and exit.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--write-iconset" {
    MainActor.assumeIsolated {
        do {
            try Ghost.writeIconset(to: URL(fileURLWithPath: CommandLine.arguments[2]))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("iconset failed: \(error)\n".utf8))
            exit(1)
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
