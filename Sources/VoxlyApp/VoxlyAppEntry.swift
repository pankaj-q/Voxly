import VoxlyCore

@main
enum VoxlyAppEntry {
    @MainActor
    static func main() {
        VoxlyRunner.run()
    }
}
