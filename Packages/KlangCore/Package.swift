// swift-tools-version: 5.10
// KlangCore – plattformunabhängiger Kern der Klang-App.
// Enthält Domain-Modelle, Netzwerk-Clients für alle freien Musikquellen,
// Warteschlangen-Logik, Songtext-Parser, Such-Ranking und Personalisierung.
// Der Code nutzt ausschließlich Foundation und lässt sich daher auch unter
// Linux bauen und testen (`swift test`).
import PackageDescription

let package = Package(
    name: "KlangCore",
    platforms: [
        .iOS("17.0"),
        .macOS("14.0")
    ],
    products: [
        .library(name: "KlangCore", targets: ["KlangCore"])
    ],
    targets: [
        .target(
            name: "KlangCore",
            path: "Sources/KlangCore"
        ),
        .testTarget(
            name: "KlangCoreTests",
            dependencies: ["KlangCore"],
            path: "Tests/KlangCoreTests"
        )
    ]
)
