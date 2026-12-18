package wtf.openstrap.openstrap_edge

/**
 * Who may tell Health Supreme that a Run Supreme or Gym Supreme session started,
 * ended, changed or was deleted (SiblingProvider). Two checks, both must pass,
 * and an unknown package or certificate fails closed:
 *
 *  1. the caller's package name starts with one of [PREFIXES] for the app it
 *     claims to be (contract: sibling_signal_v1.json);
 *  2. every signing certificate of that package is in [CERTS] for that prefix.
 *
 * Certificates are SHA-256 of the signing cert, lowercase hex, no colons. They
 * are public. One line per cert, each with where it came from; to add a build
 * (for example Play's app-signing cert) add one line under its prefix.
 */
object SiblingAllowlist {
    /** app (the signal's `app` field) to the package-name prefixes it may use. */
    val PREFIXES: Map<String, List<String>> = mapOf(
        "run" to listOf("app.runsolo", "app.runsupreme"),
        "gym" to listOf("app.gymsupreme"),
    )

    /** Package-name prefix to the signing certs allowed for packages under it. */
    val CERTS: Map<String, Set<String>> = mapOf(
        "app.runsolo" to setOf(
            // Run Supreme dogfood (app.runsolo.dogfood, CN=Run Solo dogfood): apksigner
            // --print-certs on the dogfood-latest APK, ricki2828/run-solo release.
            "40755a54b75b0d23f0a89229c5cf8b5eaf322380303a80eb6f3318c72517e1fa",
        ),
        "app.runsupreme" to setOf(
            // Run Supreme Play UPLOAD key (CN=Run Solo upload), from the app-release
            // registry, not read from an APK. A Play-installed build is re-signed
            // with Play's APP-SIGNING cert instead: not obtainable on the build host
            // (Play Console, Test and release, App signing). Add it here, one line,
            // once read; until then a Play install is refused (fails closed).
            "7f9fdcc223110b4edd835bc4ef946003f96229a495ae556c24231d0eba42fee3",
        ),
        "app.gymsupreme" to setOf(
            // Gym Supreme dogfood (app.gymsupreme.dogfood, CN=Gym Supreme dogfood):
            // apksigner --print-certs on the v0.4.2-dogfood APK, ricki2828/gym-supreme.
            "76f8fabb08f77e043bacb5c46ca9f577ca6ad418ae824e7924beed8b3eb6b51c",
        ),
    )
}
