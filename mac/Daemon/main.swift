import Foundation
import Security

SecKeychainSetUserInteractionAllowed(false)
// NSXPCListener's delegate is weak. Keep both alive after the startup task returns.
var retainedListener: NSXPCListener?
var retainedDelegate: Listener?
Task { @MainActor in
    do {
        let model = try DaemonModel()
        // Fail closed rather than serve an unsigned installation.
        _ = try Signing.requirement(identifier: "family.kinwall.mac.helper")
        let listener = NSXPCListener(machServiceName: macService)
        let delegate = Listener(model: model)
        retainedDelegate = delegate; retainedListener = listener
        listener.delegate = delegate
        model.start(); listener.resume()
    } catch {
        fputs("Kinwall service could not start: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
RunLoop.main.run()
