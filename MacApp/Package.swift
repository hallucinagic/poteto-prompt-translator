// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PotetoTranslatorEN",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "PotetoTranslatorEN", targets: ["PotetoTranslatorEN"])],
    targets: [
        .executableTarget(
            name: "PotetoTranslatorEN",
            path: "Sources",
            resources: [.copy("../Resources")]
        )
    ]
)
