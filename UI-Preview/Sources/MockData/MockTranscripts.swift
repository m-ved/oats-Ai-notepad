import Foundation

/// Realistic synthetic conversations covering 2-speaker, 3-speaker, 5-speaker,
/// overlapping/interrupted speech, long conversations, English, Hindi (Devanagari), and Hinglish.
enum MockTranscripts {
    // Stable entry IDs for clickable timestamp citations in completed meetings & AI chat
    static let designReviewDeadlineID = UUID(uuidString: "30000000-0000-0000-0000-000000000001")!
    static let designReviewWarmPaperID = UUID(uuidString: "30000000-0000-0000-0000-000000000002")!
    static let designReviewTranscriptToggleID = UUID(uuidString: "30000000-0000-0000-0000-000000000003")!
    static let inferenceBudgetID = UUID(uuidString: "30000000-0000-0000-0000-000000000004")!
    static let inferenceBluetoothID = UUID(uuidString: "30000000-0000-0000-0000-000000000005")!
    static let hinglishFreezeID = UUID(uuidString: "30000000-0000-0000-0000-000000000006")!
    static let clientSecurityID = UUID(uuidString: "30000000-0000-0000-0000-000000000007")!
    static let launchOverlapID = UUID(uuidString: "30000000-0000-0000-0000-000000000008")!

    /// Active live meeting (3 speakers + live partial line at end)
    static func activeProductSync() -> [TranscriptEntry] {
        [
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 18, text: "Thanks for jumping on. Before we lock the beta scope, I want to align on three things: onboarding friction, 8 GB Mac memory behavior, and how the note editor feels during back-to-back calls.", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Sarah Chen", speakerColorIndex: 1, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 47, text: "On onboarding, people immediately relax once they see there's no account wall and no bot joining their Zoom call. Keeping it to six brisk steps feels right.", isFinal: true),
            TranscriptEntry(id: inferenceBudgetID, speakerName: "Rohan Kulkarni", speakerColorIndex: 3, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 92, text: "For 8 GB unified memory Macs, Whisper Small and Large V3 Turbo Compressed stay comfortable as long as we keep active transcription under roughly 1.2 to 1.5 GB and unload weights cleanly after the meeting.", isFinal: true, isHighlighted: true),
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 131, text: "Agreed. Let's make sure the model picker uses plain terms like Lightweight, Balanced, and Quality instead of exposing quantization jargon.", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Sarah Chen", speakerColorIndex: 1, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 164, text: "And during an active call, the transcript panel should stay collapsed by default or sit quietly on the right so typing rough bullets stays effortless.", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Rohan Kulkarni", speakerColorIndex: 3, sourceChannel: .application, isConfirmedSpeaker: false,
                            timestampSeconds: 196, text: "I'm also checking the Bluetooth startup timestamp behavior so the first two seconds of audio align cleanly without...", isFinal: false)
        ]
    }

    /// 2-speaker Design Review (Completed meeting with clickable citations)
    static func twoSpeakerDesignReview() -> [TranscriptEntry] {
        [
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 24, text: "Let's walk through the updated macOS workspace. What stood out most when you tried taking notes in it yesterday?", isFinal: true),
            TranscriptEntry(id: designReviewWarmPaperID, speakerName: "Sarah Chen", speakerColorIndex: 1, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 58, text: "The warm paper canvas makes a huge difference over stark white. Keeping the central column around 720 points wide makes it read like Apple Notes instead of a SaaS dashboard.", isFinal: true, isHighlighted: true),
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 112, text: "Good to hear. What about the recording controls? Did the bottom bar feel distracting while you were typing?", isFinal: true),
            TranscriptEntry(id: designReviewTranscriptToggleID, speakerName: "Sarah Chen", speakerColorIndex: 1, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 148, text: "Not at all once we made it a compact bar with a quiet waveform. The one thing I'd refine is making the Enhanced Notes vs My Notes toggle unmistakable so people always know which lines they wrote versus what local AI expanded.", isFinal: true),
            TranscriptEntry(id: designReviewDeadlineID, speakerName: "Sarah Chen", speakerColorIndex: 1, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 235, text: "For the deadline, let's lock the visual tokens and sidebar hierarchy by Thursday afternoon, and ship the dark mode contrast pass by Friday at 4 PM so engineering has clean specs for next Monday.", isFinal: true, isHighlighted: true),
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 288, text: "Thursday for layout and Friday 4 PM for dark mode contrast works. I'll also add keyboard shortcuts for Command-K and toggling the transcript drawer.", isFinal: true)
        ]
    }

    /// 5-speaker Launch Readiness with realistic overlapping interruptions
    static func fiveSpeakerLaunchReadiness() -> [TranscriptEntry] {
        [
            TranscriptEntry(id: UUID(), speakerName: "Elena Morales", speakerColorIndex: 4, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 14, text: "Alright everyone, quick five-person checkpoint on our open-source preview readiness. Devika, how is Bluetooth audio capture holding up?", isFinal: true),
            TranscriptEntry(id: inferenceBluetoothID, speakerName: "Devika Nair", speakerColorIndex: 2, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 42, text: "Input-only AUHAL fixed the AirPods -10868 error completely. On the M2 Pro test run we saw 8.6% average CPU, 67 MB memory, and zero dropped frames on both streams.", isFinal: true, isHighlighted: true),
            TranscriptEntry(id: UUID(), speakerName: "Marcus Reid", speakerColorIndex: 5, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 78, text: "Wait—did that include the 277 millisecond timestamp jump right as HFP spun up?", isFinal: true, isOverlap: true),
            TranscriptEntry(id: UUID(), speakerName: "Devika Nair", speakerColorIndex: 2, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 80, text: "Yes, good catch—that one startup discontinuity happened right before system capture attached. We logged it as an open validation item to trace further.", isFinal: true, isOverlap: true),
            TranscriptEntry(id: launchOverlapID, speakerName: "Rohan Kulkarni", speakerColorIndex: 3, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 134, text: "From the model side, WhisperKit offline loading works cleanly as long as both modelFolder and tokenizerFolder are local with download set to false. Air-gapped verification is mandatory before we check the offline box.", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 185, text: "And remember: zero personal paths, zero model binaries in Git, and no final license file committed until Tom signs off on MIT versus Apache-2.0.", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Siddharth Rao", speakerColorIndex: 4, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 226, text: "I'm running the 60-minute drift and silence-hallucination endurance matrix on both 16 GB and 8 GB machines next week before we tag anything public.", isFinal: true)
        ]
    }

    /// Hinglish (Natural Hindi-English code-switching) sprint planning
    static func hinglishSprintPlanning() -> [TranscriptEntry] {
        [
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 15, text: "Morning guys. Aaj ka focus simple rakhte hain — Sprint 14 ke priorities aur offline Hindi-Hinglish accuracy check karte hain.", isFinal: true, languageTag: "Hinglish"),
            TranscriptEntry(id: hinglishFreezeID, speakerName: "Kabir Verma", speakerColorIndex: 1, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 48, text: "Kal shaam tak UI prototype ka freeze kar dete hain, because Priya ko Friday morning user testing sessions run karne hain.", isFinal: true, isHighlighted: true, languageTag: "Hinglish"),
            TranscriptEntry(id: UUID(), speakerName: "Priya Sharma", speakerColorIndex: 2, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 86, text: "Haan bilkul. Last week ke interviews mein teen founders ne bola ki unhe Romanized Hinglish transcript padhna zyada natural lagta hai, par kuch users Devanagari bhi chahte hain.", isFinal: true, languageTag: "Hinglish"),
            TranscriptEntry(id: UUID(), speakerName: "Rohan Kulkarni", speakerColorIndex: 3, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 129, text: "Whisper Large V3 Turbo compressed par Hinglish kaafi solid aa raha hai, bas short filler words jaise 'accha', 'matlab', aur 'haan' ko English mein mishear na kare, uske liye benchmark fixtures add kar rahe hain.", isFinal: true, languageTag: "Hinglish"),
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 174, text: "Perfect. Toh Friday user sessions ke liye command palette, folder rename, aur offline model manager sab clickable rakhte hain.", isFinal: true, languageTag: "Hinglish")
        ]
    }

    /// Hindi (Devanagari) product feedback interview
    static func hindiProductInterview() -> [TranscriptEntry] {
        [
            TranscriptEntry(id: UUID(), speakerName: "Priya Sharma", speakerColorIndex: 2, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 12, text: "नमस्ते मीरा जी, आज के सेशन के लिए धन्यवाद। आप रोज़ाना कितनी मीटिंग्स में नोट्स लेती हैं?", isFinal: true, languageTag: "Hindi"),
            TranscriptEntry(id: UUID(), speakerName: "Meera Krishnan", speakerColorIndex: 3, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 38, text: "नमस्ते प्रिया। लगभग पाँच से छह कॉल रोज़ होती हैं। सबसे बड़ी परेशानी यह है कि डॉक्टरों और क्लिनिक टीम के साथ बातचीत बेहद निजी होती है, इसलिए क्लाउड बॉट इस्तेमाल नहीं कर सकते।", isFinal: true, isHighlighted: true, languageTag: "Hindi"),
            TranscriptEntry(id: UUID(), speakerName: "Priya Sharma", speakerColorIndex: 2, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 82, text: "अगर पूरा ट्रांसक्रिप्शन और नोट्स आपके Mac पर ही ऑफ़लाइन चलें, बिना इंटरनेट या अकाउंट के, तो क्या वह आपकी टीम के लिए उपयोगी होगा?", isFinal: true, languageTag: "Hindi"),
            TranscriptEntry(id: UUID(), speakerName: "Meera Krishnan", speakerColorIndex: 3, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 118, text: "बिल्कुल! बस इंटरफ़ेस शांत और आसान होना चाहिए ताकि मीटिंग के बीच में मुख्य बिंदु लिखते समय ध्यान न भटके।", isFinal: true, languageTag: "Hindi")
        ]
    }

    /// Long detailed client discovery call (Northstar Labs)
    static func longClientDiscoveryCall() -> [TranscriptEntry] {
        [
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 20, text: "Hannah and Daniel, appreciate you making time. We'd love to understand what your engineering and security teams need before adopting a local meeting assistant.", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Hannah Lindqvist", speakerColorIndex: 3, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 56, text: "Our PMs love the note-first workflow where you write messy bullets and get clean action items after. What blocked every commercial tool was cloud audio upload.", isFinal: true),
            TranscriptEntry(id: clientSecurityID, speakerName: "Daniel Okafor", speakerColorIndex: 5, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 108, text: "Right. Our policy is zero audio leaving the laptop, zero mandatory accounts, and deterministic offline model installation from an internal artifact mirror with SHA-256 verification.", isFinal: true, isHighlighted: true),
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 158, text: "That matches our exact architecture. You can import a local model directory without Wi-Fi, verify every file checksum, and run completely air-gapped.", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Hannah Lindqvist", speakerColorIndex: 3, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 212, text: "Can people still search across past meetings and jump straight to the quote in the transcript when they want to double-check a decision?", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Aarav Mehta", speakerColorIndex: 0, sourceChannel: .microphone, isConfirmedSpeaker: true,
                            timestampSeconds: 254, text: "Yes. Every enhanced bullet and chat answer links back to the original timestamped transcript segment, while preserving your unedited notes untouched.", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Daniel Okafor", speakerColorIndex: 5, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 318, text: "Also verify that nothing executes arbitrary scripts inside imported model folders and that recordings stay in user-controlled folders with straightforward one-click deletion.", isFinal: true),
            TranscriptEntry(id: UUID(), speakerName: "Hannah Lindqvist", speakerColorIndex: 3, sourceChannel: .application, isConfirmedSpeaker: true,
                            timestampSeconds: 372, text: "If those hold in your pilot build, we'd happily test with twelve MacBook Pro users across product and security next month.", isFinal: true)
        ]
    }

    /// Sample presets for the interactive Live Transcript switcher
    static let samplePresets: [(label: String, entries: () -> [TranscriptEntry])] = [
        ("Active 3-Speaker Sync", activeProductSync),
        ("2-Speaker Design Review", twoSpeakerDesignReview),
        ("5-Speaker Overlap & Interruptions", fiveSpeakerLaunchReadiness),
        ("Hinglish Sprint Planning", hinglishSprintPlanning),
        ("Hindi Customer Interview", hindiProductInterview),
        ("Long Client Discovery Call", longClientDiscoveryCall)
    ]
}
