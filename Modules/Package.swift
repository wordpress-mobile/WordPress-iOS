// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Modules",
    platforms: [
        .iOS(.v18),
        .macOS(.v14)
    ],
    products: XcodeSupport.products + [
        .library(name: "AsyncImageKit", targets: ["AsyncImageKit"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "FormattableContentKit", targets: ["FormattableContentKit"]),
        .library(name: "GutenbergProcessors", targets: ["GutenbergProcessors"]),
        .library(name: "HTTPFixtures", targets: ["HTTPFixtures"]),
        .library(name: "JetpackStats", targets: ["JetpackStats"]),
        .library(name: "JetpackSocial", targets: ["JetpackSocial"]),
        .library(name: "JetpackStatsWidgetsCore", targets: ["JetpackStatsWidgetsCore"]),
        .library(name: "NotificationServiceExtensionCore", targets: ["NotificationServiceExtensionCore"]),
        .library(name: "ShareExtensionCore", targets: ["ShareExtensionCore"]),
        .library(name: "SFHFKeychainUtils", targets: ["SFHFKeychainUtils"]),
        .library(name: "Support", targets: ["Support"]),
        .library(name: "TextBundle", targets: ["TextBundle"]),
        .library(name: "WordPressFlux", targets: ["WordPressFlux"]),
        .library(name: "WordPressShared", targets: ["WordPressShared"]),
        .library(name: "WordPressUI", targets: ["WordPressUI"]),
        .library(name: "WordPressIntelligence", targets: ["WordPressIntelligence"]),
        .library(name: "WordPressReader", targets: ["WordPressReader"]),
        .library(name: "WordPressCore", targets: ["WordPressCore"]),
        .library(name: "WordPressCoreProtocols", targets: ["WordPressCoreProtocols"]),
        .library(name: "WordPressKit", targets: ["WordPressKit"]),
        .library(name: "WordPressData", targets: ["WordPressData"]),
        .library(name: "WordPressMediaLibrary", targets: ["WordPressMediaLibrary"]),
        .library(name: "WordPressComments", targets: ["WordPressComments"])
    ],
    dependencies: [
        .package(url: "https://github.com/airbnb/lottie-ios", from: "4.4.0"),
        .package(url: "https://github.com/AliSoftware/OHHTTPStubs", from: "9.1.0"),
        .package(url: "https://github.com/apple/swift-collections", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.2"),
        .package(url: "https://github.com/Automattic/Automattic-Tracks-iOS", from: "4.3.1"),
        .package(url: "https://github.com/Automattic/AutomatticAbout-swift", from: "1.1.5"),
        .package(url: "https://github.com/Automattic/Gravatar-SDK-iOS", from: "3.4.0"),
        .package(url: "https://github.com/Automattic/Gridicons-iOS", branch: "develop"),
        .package(url: "https://github.com/ChartsOrg/Charts", from: "5.0.0"),
        .package(url: "https://github.com/CocoaLumberjack/CocoaLumberjack", from: "3.8.5"),
        .package(url: "https://github.com/daltoniam/Starscream", from: "4.0.8"),
        .package(url: "https://github.com/erikdoe/ocmock", revision: "2c0bfd373289f4a7716db5d6db471640f91a6507"),
        .package(url: "https://github.com/johnxnguyen/Down", branch: "master"),
        .package(url: "https://github.com/kaishin/Gifu", from: "3.4.1"),
        .package(url: "https://github.com/scinfu/SwiftSoup", exact: "2.13.6"),
        .package(url: "https://github.com/squarefrog/UIDeviceIdentifier", from: "2.3.0"),
        // We can remove the SVProgressHUD fork once this PR is merged: https://github.com/SVProgressHUD/SVProgressHUD/pull/1131
        .package(url: "https://github.com/automattic/SVProgressHUD", branch: "master"),

        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19"),
        .package(url: "https://github.com/wordpress-mobile/MediaEditor-iOS", from: "1.3.0"),
        .package(url: "https://github.com/wordpress-mobile/NSObject-SafeExpectations", from: "0.0.6"),
        .package(url: "https://github.com/wordpress-mobile/wpxmlrpc", from: "0.9.0"),
        .package(
            url: "https://github.com/wordpress-mobile/NSURL-IDN",
            revision: "b34794c9a3f32312e1593d4a3d120572afa0d010"
        ),
        .package(url: "https://github.com/zendesk/support_sdk_ios", from: "8.0.3"),
        .package(url: "https://github.com/wordpress-mobile/GutenbergKit", from: "0.21.0"),
        .package(
            url: "https://github.com/automattic/wordpress-rs",
            // `trunk-build` at wordpress-rs trunk f719b4c, for the in-app feedback endpoint (#1836).
            // TODO: Switch to the next release before merging.
            revision: "3ae53f0c2f6ea91799df2216d9d5342bf71c3388"
        ),
        .package(
            url: "https://github.com/Automattic/color-studio",
            revision: "bf141adc75e2769eb469a3e095bdc93dc30be8de"
        ),
        .package(url: "https://github.com/wordpress-mobile/AztecEditor-iOS", from: "1.20.0"),
        .package(url: "https://github.com/kean/Pulse", from: "5.0.0")
    ],
    targets: XcodeSupport.targets + [
        .target(
            name: "AsyncImageKit",
            dependencies: [
                .product(name: "Collections", package: "swift-collections"),
                .product(name: "Gifu", package: "Gifu"),
                .product(name: "Logging", package: "swift-log")
            ]
        ),
        .target(
            name: "AztecExtensions",
            dependencies: [
                "WordPressShared",
                "WordPressSharedUI",
                .product(name: "Gridicons", package: "Gridicons-iOS"),
                .product(name: "Aztec", package: "AztecEditor-iOS")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(name: "BuildSettingsKit"),
        .target(
            name: "DesignSystem",
            dependencies: [
                "BuildSettingsKit",
                .product(name: "ColorStudio", package: "color-studio")
            ],
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "FormattableContentKit",
            dependencies: [
                "WordPressShared",
                "WordPressSharedUI",
                "WordPressUI",
                // TODO: Remove — It's here just for a NSMutableParagraphStyle init helper
                "WordPressKit",
                .product(name: "Gridicons", package: "Gridicons-iOS")
            ],
            // Set to v5 to avoid @Sendable warnings and errors
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Answers the app's requests from fixtures, for the UI tests. Every file is wrapped in
        // `#if UI_TEST_HTTP_FIXTURES`, so the module is empty unless the build sets that
        // condition, and the app that ships has none of it. See docs/ui-tests.md.
        .target(name: "HTTPFixtures"),
        .target(
            name: "JetpackStats",
            dependencies: [
                "WordPressUI",
                "WordPressKit",
                "WordPressShared",
                "WordPressSharedUI"
            ],
            resources: [.process("Resources")]
        ),
        .target(
            name: "JetpackStatsWidgetsCore",
            dependencies: ["BuildSettingsKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "JetpackSocial",
            dependencies: [
                "AsyncImageKit",
                "DesignSystem",
                "WordPressShared",
                "WordPressSharedUI",
                "WordPressUI",
                "WordPressCore",
                .product(name: "WordPressAPI", package: "wordpress-rs"),
                .product(name: "Logging", package: "swift-log")
            ],
            resources: [.process("Resources")]
        ),
        .target(
            name: "WordPressMediaLibrary",
            dependencies: [
                "AsyncImageKit",
                "DesignSystem",
                "WordPressShared",
                "WordPressUI",
                "WordPressCore",
                .product(name: "WordPressAPI", package: "wordpress-rs"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "Collections", package: "swift-collections")
            ]
        ),
        .testTarget(
            name: "WordPressMediaLibraryTests",
            dependencies: [
                .target(name: "WordPressMediaLibrary"),
                .product(name: "WordPressAPI", package: "wordpress-rs")
            ]
        ),
        .target(
            name: "WordPressComments",
            dependencies: [
                "AsyncImageKit",
                "DesignSystem",
                "WordPressShared",
                "WordPressUI",
                "WordPressCore",
                .product(name: "WordPressAPI", package: "wordpress-rs"),
                .product(name: "Logging", package: "swift-log")
            ]
        ),
        .testTarget(
            name: "WordPressCommentsTests",
            dependencies: [
                .target(name: "WordPressComments"),
                .product(name: "WordPressAPI", package: "wordpress-rs")
            ]
        ),
        .target(
            name: "ShareExtensionCore",
            dependencies: [
                "BuildSettingsKit",
                "SFHFKeychainUtils",
                "WordPressShared",
                "WordPressKit",
                // Even though the extension is all in Swift, we need to include the Objective-C
                // version of CocoaLumberjack to avoid linking issues with other dependencies that
                // use it.
                //
                // Example:
                //
                // Undefined symbols for architecture arm64:
                //  "_OBJC_CLASS_$_DDLog", referenced from:
                //       in SharedCoreDataStack.o
                .product(name: "CocoaLumberjack", package: "CocoaLumberjack"),
                .product(name: "CocoaLumberjackSwift", package: "CocoaLumberjack"),
                .product(name: "Logging", package: "swift-log")
            ],
            resources: [.process("Resources/Extensions.xcdatamodeld")]
        ),
        .target(
            name: "NotificationServiceExtensionCore",
            dependencies: ["BuildSettingsKit"]
        ),
        // SFHFKeychainUtils is an old Objective-C keychain wrapper.
        // The implementatoin predates ARC, hence the dedicated target with ARC disabled, for the time being.
        .target(
            name: "SFHFKeychainUtils",
            cSettings: [.unsafeFlags(["-fno-objc-arc"])]
        ),
        .target(
            name: "Support",
            dependencies: [
                "AsyncImageKit",
                "DesignSystem",
                "WordPressCoreProtocols",
                "WordPressUI"
            ]
        ),
        .target(name: "TextBundle"),
        .target(
            name: "TracksMini",
            dependencies: ["BuildSettingsKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(name: "WordPressFlux", swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(
            name: "WordPressCore",
            dependencies: [
                "WordPressCoreProtocols",
                "WordPressShared",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "WordPressAPI", package: "wordpress-rs")
            ]
        ),
        .target(
            name: "WordPressCoreProtocols",
            dependencies: [
                // This package should never have dependencies – it exists to expose protocols implemented in WordPressCore
                // to UI code, because `wordpress-rs` doesn't work nicely with previews.
            ]
        ),
        .target(
            name: "WordPressIntelligence",
            dependencies: [
                "WordPressShared",
                .product(name: "SwiftSoup", package: "SwiftSoup")
            ]
        ),
        .target(name: "WordPressLegacy", dependencies: ["DesignSystem", "WordPressShared"]),
        .target(
            name: "WordPressSharedObjC",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "WordPressSharedObjCUI",
            dependencies: ["WordPressSharedObjC"],
            resources: [.process("Resources")],
            publicHeadersPath: "include",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "WordPressShared",
            dependencies: [
                "BuildSettingsKit",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "SwiftSoup", package: "SwiftSoup"),
                .target(name: "SFHFKeychainUtils"),
                .target(name: "WordPressSharedObjC"),
                // UIKit-only; drop on macOS so WordPressShared builds cross-platform.
                .target(
                    name: "WordPressSharedObjCUI",
                    condition: .when(platforms: [.iOS, .macCatalyst, .tvOS, .watchOS, .visionOS])
                )
            ],
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "WordPressSharedUI",
            dependencies: [
                "WordPressShared",
                "WordPressSharedObjCUI"
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(name: "WordPressTesting", resources: [.process("Resources")]),
        .target(
            name: "WordPressUI",
            dependencies: [
                "AsyncImageKit",
                "DesignSystem",
                "WordPressShared",
                "WordPressLegacy",
                .product(name: "ColorStudio", package: "color-studio")
            ],
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "WordPressKitModels",
            dependencies: [
                "NSObject-SafeExpectations",
                "WordPressShared"
            ]
        ),
        .target(
            name: "WordPressKitObjC",
            dependencies: [
                "NSObject-SafeExpectations",
                "wpxmlrpc",
                "WordPressShared",
                "WordPressKitModels"
            ],
            publicHeadersPath: "include",
            cSettings: [
                .define("NS_BLOCK_ASSERTIONS", to: "1", .when(configuration: .release))
            ],
        ),
        .target(
            name: "WordPressKit",
            dependencies: [
                "WordPressKitObjC",
                "WordPressKitModels",
                "NSObject-SafeExpectations",
                "WordPressShared",
                "wpxmlrpc"
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "WordPressData",
            dependencies: [
                "BuildSettingsKit",
                "FormattableContentKit",
                "SFHFKeychainUtils",
                "WordPressShared",
                "WordPressKit",
                .product(name: "CocoaLumberjack", package: "CocoaLumberjack"),
                .product(name: "CocoaLumberjackSwift", package: "CocoaLumberjack"),
                .product(name: "Gravatar", package: "Gravatar-SDK-iOS"),
                .product(name: "NSURL-IDN", package: "NSURL-IDN"),
                .product(name: "WordPressAPI", package: "wordpress-rs"),
                .product(name: "Logging", package: "swift-log")
            ],
            resources: [.process("Resources")],
            swiftSettings: [
                .swiftLanguageMode(.v5),
                // The Xcode target this module replaced compiled bare slash regex
                // literals (e.g. ReaderPost.swift); plain Swift 5 mode does not.
                .enableUpcomingFeature("BareSlashRegexLiterals")
            ]
        ),
        .target(
            name: "GutenbergProcessors",
            dependencies: [.product(name: "SwiftSoup", package: "SwiftSoup")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "WordPressReader",
            dependencies: [
                "AsyncImageKit",
                "WordPressUI",
                "WordPressShared",
                "WordPressSharedUI",
                .product(name: "SwiftSoup", package: "SwiftSoup")
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "HTTPFixturesTests", dependencies: ["HTTPFixtures"]),
        .testTarget(name: "JetpackStatsTests", dependencies: ["JetpackStats"]),
        .testTarget(
            name: "JetpackStatsWidgetsCoreTests",
            dependencies: [.target(name: "JetpackStatsWidgetsCore")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "DesignSystemTests",
            dependencies: [.target(name: "DesignSystem")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "WordPressFluxTests",
            dependencies: ["WordPressFlux"],
            exclude: ["WordPressFluxTests.xctestplan"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "AsyncImageKitTests",
            dependencies: [
                .target(name: "AsyncImageKit"),
                .target(name: "WordPressTesting"),
                .product(name: "OHHTTPStubsSwift", package: "OHHTTPStubs")
            ]
        ),
        .testTarget(
            name: "WordPressSharedTests",
            dependencies: [.target(name: "WordPressShared"), .target(name: "WordPressSharedUI")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "WordPressDataTests",
            dependencies: [
                "WordPressData",
                "WordPressKit",
                "WordPressKitModels",
                "WordPressShared"
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "WordPressSharedObjCTests",
            dependencies: [
                .target(name: "WordPressShared"), .target(name: "WordPressSharedObjCUI"),
                .target(name: "WordPressTesting")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "WordPressUIUnitTests",
            dependencies: [
                .target(name: "WordPressUI"),
                .target(name: "WordPressSharedUI"),
                .product(name: "OHHTTPStubsSwift", package: "OHHTTPStubs")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "WordPressCoreTests", dependencies: [.target(name: "WordPressCore")]),
        .testTarget(name: "WordPressIntelligenceTests", dependencies: [.target(name: "WordPressIntelligence")]),
        .testTarget(
            name: "GutenbergProcessorsTests",
            dependencies: [
                .target(name: "GutenbergProcessors"),
                .product(name: "SwiftSoup", package: "SwiftSoup")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "WordPressReaderTests", dependencies: [.target(name: "WordPressReader")]),
        .testTarget(
            name: "SupportTests",
            dependencies: [
                .target(name: "Support"),
                .target(name: "WordPressCoreProtocols")
            ]
        ),
        .testTarget(
            name: "JetpackSocialTests",
            dependencies: [
                .target(name: "JetpackSocial"),
                .product(name: "OHHTTPStubsSwift", package: "OHHTTPStubs")
            ]
        )
    ]
)

// MARK: - XcodeSupport (Xcode Targets)

/// The following section specifies dependencies for the respective Xcode targets.
/// You can add internal or third-party dependencies to these targets or even
/// source files and resources.
///
/// - note: SwiftPM automatically detects which modules are shared between
/// multiple targets and decides when to use dynamic frameworks.
///
/// ## Known Issues
///
///   - SwiftPM copies resource bundles from a target, including dynamic frameworks,
/// into every target that depends on it. Make sure to avoid including frameworks
/// with large resources bundled into multiple targets.
enum XcodeSupport {
    static var products: [Product] {
        [
            .library(name: "XcodeTarget_App", targets: ["XcodeTarget_App"]),
            .library(name: "XcodeTarget_Keystone", targets: ["XcodeTarget_Keystone"]),
            .library(name: "XcodeTarget_WordPressTests", targets: ["XcodeTarget_WordPressTests"]),
            .library(name: "XcodeTarget_WordPressKitTests", targets: ["XcodeTarget_WordPressKitTests"]),
            .library(name: "XcodeTarget_ShareExtension", targets: ["XcodeTarget_ShareExtension"]),
            .library(name: "XcodeTarget_DraftActionExtension", targets: ["XcodeTarget_DraftActionExtension"]),
            .library(
                name: "XcodeTarget_NotificationServiceExtension",
                targets: ["XcodeTarget_NotificationServiceExtension"]
            ),
            .library(name: "XcodeTarget_StatsWidget", targets: ["XcodeTarget_StatsWidget"])
        ]
    }

    static var targets: [Target] {
        let shareAndDraftExtensionsDependencies: [Target.Dependency] = [
            "AztecExtensions",
            "BuildSettingsKit",
            "SFHFKeychainUtils",
            "ShareExtensionCore",
            "WordPressShared",
            "WordPressSharedUI",
            "WordPressUI",
            "TextBundle",
            "TracksMini",
            "WordPressKit",
            // Even though the extensions are all in Swift, we need to include the Objective-C
            // version of CocoaLumberjack to avoid linking issues with other dependencies that
            // use it.
            //
            // Example:
            //
            // Undefined symbols for architecture arm64:
            //  "_OBJC_CLASS_$_DDLog", referenced from:
            //       in AppExtensionsService.o
            .product(name: "CocoaLumberjack", package: "CocoaLumberjack"),
            .product(name: "CocoaLumberjackSwift", package: "CocoaLumberjack"),
            .product(name: "Down", package: "Down"),
            .product(name: "Gridicons", package: "Gridicons-iOS"),
            .product(name: "SVProgressHUD", package: "SVProgressHUD"),
            .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            .product(name: "Aztec", package: "AztecEditor-iOS"),
            .product(name: "WordPressEditor", package: "AztecEditor-iOS"),
            .product(name: "Logging", package: "swift-log")
        ]

        let testDependencies: [Target.Dependency] = [
            .product(name: "OHHTTPStubsSwift", package: "OHHTTPStubs"),
            .product(name: "OCMock", package: "OCMock")
        ]

        let keystoneDependencies: [Target.Dependency] = [
            "AsyncImageKit",
            "AztecExtensions",
            "DesignSystem",
            "BuildSettingsKit",
            "FormattableContentKit",
            "GutenbergProcessors",
            "HTTPFixtures",
            "JetpackSocial",
            "JetpackStats",
            "JetpackStatsWidgetsCore",
            "NotificationServiceExtensionCore",
            "SFHFKeychainUtils",
            "ShareExtensionCore",
            "Support",
            "WordPressFlux",
            "WordPressIntelligence",
            "WordPressShared",
            "WordPressSharedUI",
            "WordPressSharedObjCUI",
            "WordPressLegacy",
            "WordPressMediaLibrary",
            "WordPressComments",
            "WordPressReader",
            "WordPressUI",
            "WordPressCore",
            "WordPressKit",
            "WordPressData",
            .product(name: "AutomatticAbout", package: "AutomatticAbout-swift"),
            .product(name: "AutomatticTracks", package: "Automattic-Tracks-iOS"),
            .product(name: "CocoaLumberjack", package: "CocoaLumberjack"),
            .product(name: "CocoaLumberjackSwift", package: "CocoaLumberjack"),
            .product(name: "CocoaLumberjackSwiftLogBackend", package: "CocoaLumberjack"),
            .product(name: "DGCharts", package: "Charts"),
            .product(name: "Down", package: "Down"),
            .product(name: "Gifu", package: "Gifu"),
            .product(name: "Gravatar", package: "Gravatar-SDK-iOS"),
            .product(name: "GravatarUI", package: "Gravatar-SDK-iOS"),
            .product(name: "Gridicons", package: "Gridicons-iOS"),
            .product(name: "GutenbergKit", package: "GutenbergKit"),
            .product(name: "Lottie", package: "lottie-ios"),
            .product(name: "MediaEditor", package: "MediaEditor-iOS"),
            .product(name: "NSObject-SafeExpectations", package: "NSObject-SafeExpectations"),
            .product(name: "NSURL-IDN", package: "NSURL-IDN"),
            .product(name: "Pulse", package: "Pulse"),
            .product(name: "PulseUI", package: "Pulse"),
            .product(name: "Starscream", package: "Starscream"),
            .product(name: "SVProgressHUD", package: "SVProgressHUD"),
            .product(name: "SwiftSoup", package: "SwiftSoup"),
            .product(name: "UIDeviceIdentifier", package: "UIDeviceIdentifier"),
            .product(name: "ZendeskSupportSDK", package: "support_sdk_ios"),
            .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            .product(name: "WordPressAPI", package: "wordpress-rs"),
            .product(name: "ColorStudio", package: "color-studio"),
            .product(name: "Aztec", package: "AztecEditor-iOS"),
            .product(name: "WordPressEditor", package: "AztecEditor-iOS"),
            .product(name: "Logging", package: "swift-log")
        ]

        return [
            .xcodeTarget("XcodeTarget_App", dependencies: keystoneDependencies),
            .xcodeTarget("XcodeTarget_Keystone", dependencies: keystoneDependencies),
            .xcodeTarget(
                "XcodeTarget_WordPressTests",
                dependencies: testDependencies + [
                    "FormattableContentKit",
                    "WordPressData",
                    "WordPressKit",
                    "WordPressShared",
                    "WordPressSharedUI",
                    "WordPressUI",
                    .product(name: "Gravatar", package: "Gravatar-SDK-iOS"),
                    .product(name: "WordPressAPI", package: "wordpress-rs")
                ]
            ),
            .xcodeTarget(
                "XcodeTarget_WordPressKitTests",
                dependencies: testDependencies + [
                    "wpxmlrpc",
                    "WordPressKit"
                ]
            ),
            .xcodeTarget("XcodeTarget_ShareExtension", dependencies: shareAndDraftExtensionsDependencies),
            .xcodeTarget("XcodeTarget_DraftActionExtension", dependencies: shareAndDraftExtensionsDependencies),
            .xcodeTarget(
                "XcodeTarget_NotificationServiceExtension",
                dependencies: [
                    "BuildSettingsKit",
                    "FormattableContentKit",
                    "NotificationServiceExtensionCore",
                    "SFHFKeychainUtils",
                    "TracksMini",
                    "WordPressShared",
                    // Even though the extensions are all in Swift, we need to include the Objective-C
                    // version of CocoaLumberjack to avoid linking issues with other dependencies that
                    // use it.
                    //
                    // Example:
                    //
                    // EmitSwiftModule normal arm64 (in target 'WordPressNotificationServiceExtension' from project 'WordPress')
                    //    cd /path/to/repo/WordPress
                    //
                    // <unknown>:0: error: missing required modules: 'CocoaLumberjack', 'CocoaLumberjackSwiftSupport'
                    .product(name: "CocoaLumberjack", package: "CocoaLumberjack"),
                    .product(name: "CocoaLumberjackSwift", package: "CocoaLumberjack")
                ]
            ),
            .xcodeTarget(
                "XcodeTarget_StatsWidget",
                dependencies: [
                    "BuildSettingsKit",
                    "JetpackStatsWidgetsCore",
                    "SFHFKeychainUtils",
                    "TracksMini",
                    "WordPressShared",
                    "WordPressUI",
                    "WordPressKit",
                    // Even though the extensions are all in Swift, we need to include the Objective-C
                    // version of CocoaLumberjack to avoid linking issues with other dependencies that
                    // use it.
                    //
                    // Example:
                    //
                    // Undefined symbols for architecture arm64:
                    //  "_OBJC_CLASS_$_DDLog", referenced from:
                    //       in AppExtensionsService.o
                    .product(name: "CocoaLumberjack", package: "CocoaLumberjack"),
                    .product(name: "CocoaLumberjackSwift", package: "CocoaLumberjack"),
                    .product(name: "Logging", package: "swift-log")
                ]
            )
        ]
    }
}

extension Target {
    static func xcodeTarget(_ name: String, dependencies: [Dependency]) -> Target {
        .target(name: name, dependencies: dependencies, path: "Sources/XcodeSupport/\(name)")
    }
}
