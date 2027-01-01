// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MBoardCore",
    products: [.library(name: "MBoardCore", targets: ["MBoardCore"])],
    targets: [
        .target(name: "MBoardCore", path: "Core", resources: [.copy("Resources/EmojiSuggestions.tsv"), .copy("Resources/EnglishNextWords.tsv"),
            .copy("Resources/PrefixPredictions.mbp"), .copy("Resources/PrefixPredictions-LICENSE.txt"), .copy("Resources/EnglishSpelling.txt"),
            .copy("Resources/BurmeseWords.txt"), .copy("Resources/BurmeseWords-LICENSE.txt"),
            .copy("Resources/BurmeseNextWords.tsv"), .copy("Resources/BurmeseRanked.txt"), .copy("Resources/conversational.txt"),
            .copy("Resources/shn.txt"), .copy("Resources/mnw.txt"), .copy("Resources/ksw.txt"),
            .copy("Resources/RegionalWords-LICENSE.txt")]),
        .testTarget(name: "MBoardCoreTests", dependencies: ["MBoardCore"], path: "Tests",
                    resources: [.copy("Fixtures/GboardBurmese.tsv")])
    ]
)
