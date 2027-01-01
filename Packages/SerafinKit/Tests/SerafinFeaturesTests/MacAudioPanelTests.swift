#if targetEnvironment(macCatalyst)
    import Testing

    @testable import SerafinFeatures

    @MainActor struct MacAudioPanelTests {
        @Test func aWideWindowStartsWithTheSong() {
            let panel = MacAudioPanel()
            #expect(panel.showing == .song)
            panel.toggle(.song)
            #expect(panel.showing == nil)
        }

        @Test(arguments: [MacAudioPanel.Page.song, .lyrics, .queue])
        func aSmallWindowOpensThePanelOnlyWhenAsked(page: MacAudioPanel.Page) {
            let panel = MacAudioPanel()
            panel.hasRoom = false
            #expect(panel.showing == nil)
            panel.toggle(page)
            #expect(panel.showing == page)
            panel.toggle(page)
            #expect(panel.showing == nil)
        }

        @Test func anOpenedPanelStaysAsTheWindowShrinks() {
            let panel = MacAudioPanel()
            panel.toggle(.queue)
            panel.hasRoom = false
            #expect(panel.showing == .queue)
            panel.close()
            panel.hasRoom = true
            #expect(panel.showing == nil)
        }
    }
#endif
