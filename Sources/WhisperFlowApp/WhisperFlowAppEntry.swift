import WhisperFlowCore

@main
enum WhisperFlowAppEntry {
    @MainActor
    static func main() {
        WhisperFlowRunner.run()
    }
}
