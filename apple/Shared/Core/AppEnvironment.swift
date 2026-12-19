import SwiftUI

/// Creates the app's shared objects once and hands them to every view through the environment
@MainActor
final class AppEnvironment {
    let generator: ImageGenerator
    let gallery: GalleryStore
    let prompts: PromptLibrary
    let catalog: ModelCatalog
    let session: CreateSession
    let tokenCounter: PromptTokenCounter
    let router: AppRouter
    let enhancer: PromptEnhancer
    let store: ModelStore
    let video: VideoStudio

    init(initialSection: AppSection) {
        let generator = ImageGenerator()
        let gallery = GalleryStore()
        let prompts = PromptLibrary()
        self.generator = generator
        self.gallery = gallery
        self.prompts = prompts
        catalog = ModelCatalog(generator: generator)
        session = CreateSession(generator: generator, gallery: gallery, prompts: prompts)
        tokenCounter = PromptTokenCounter()
        router = AppRouter(initial: initialSection)
        enhancer = PromptEnhancer()
        store = ModelStore(catalog: catalog)
        video = VideoStudio(generator: generator, session: session)
        let catalog = self.catalog
        session.catalogScanned = { [weak catalog] in catalog?.hasScanned ?? true }
    }
}

extension View {
    func appEnvironment(_ environment: AppEnvironment) -> some View {
        self
            .environment(environment.generator)
            .environment(environment.gallery)
            .environment(environment.prompts)
            .environment(environment.catalog)
            .environment(environment.session)
            .environment(environment.tokenCounter)
            .environment(environment.router)
            .environment(environment.enhancer)
            .environment(environment.store)
            .environment(environment.video)
    }
}
