#if os(macOS)
import CoreAudio
import Testing
@testable import ArohaVoice

@Suite struct VoiceRouteTests {
    static let hdpn: UInt32 = 0x6864_706E

    static func device(_ uid: String, _ transport: UInt32, input: [UInt32] = [], output: [UInt32] = [],
                       dataSource: UInt32? = nil) -> AudioDevice {
        AudioDevice(AudioDeviceProperties(uid: uid, name: uid, transport: transport, inputTerminals: input,
                                          outputTerminals: output, dataSource: dataSource))
    }

    // The raw codes are the USB ones, as an Apple silicon MacBook reports its own parts.
    static let mic = device("mic", kAudioDeviceTransportTypeBuiltIn, input: [0x0201])
    static let speakers = device("speakers", kAudioDeviceTransportTypeBuiltIn, output: [0x0301])
    static let btMic = device("bt-in", kAudioDeviceTransportTypeBluetooth,
                              input: [kAudioStreamTerminalTypeHeadsetMicrophone])
    static let usbMic = device("usb-mic", kAudioDeviceTransportTypeUSB, input: [kAudioStreamTerminalTypeMicrophone])

    func route(_ output: AudioDevice?, inputs: [AudioDevice] = [mic], defaultInput: String? = "mic",
               chosen: String? = nil, headphones: [String: Bool] = [:]) -> VoiceRoute {
        VoiceRoute.decide(output: output, inputs: inputs, defaultInput: defaultInput, chosen: chosen,
                          headphones: headphones)
    }

    @Test func builtInSpeakersAreProcessed() {
        #expect(route(Self.speakers) == VoiceRoute(processing: true, inputUID: nil))
    }

    @Test(arguments: [
        // Headphone jack as its own device, and as a data source switch of the speakers.
        device("jack", kAudioDeviceTransportTypeBuiltIn, output: [kAudioStreamTerminalTypeHeadphones]),
        device("switched", kAudioDeviceTransportTypeBuiltIn, output: [kAudioStreamTerminalTypeSpeaker],
               dataSource: hdpn),
        device("usb-headset", kAudioDeviceTransportTypeUSB, input: [0x0402], output: [0x0402]),
        device("usb-headphones", kAudioDeviceTransportTypeUSB, output: [0x0302]),
    ])
    func headphonesAreNotProcessed(_ output: AudioDevice) {
        #expect(!route(output).processing)
    }

    @Test(arguments: [
        device("bt-unknown", kAudioDeviceTransportTypeBluetooth, output: [kAudioStreamTerminalTypeUnknown]),
        device("bt-hdph", kAudioDeviceTransportTypeBluetooth, output: [kAudioStreamTerminalTypeHeadphones]),
        device("btle-hdph", kAudioDeviceTransportTypeBluetoothLE, output: [kAudioStreamTerminalTypeHeadphones]),
        device("usb-speaker", kAudioDeviceTransportTypeUSB, output: [0x0301]),
        device("usb-desktop-speaker", kAudioDeviceTransportTypeUSB, output: [0x0304]),
        device("hdmi", kAudioDeviceTransportTypeHDMI, output: [kAudioStreamTerminalTypeHDMI]),
        device("airplay", kAudioDeviceTransportTypeAirPlay, output: [kAudioStreamTerminalTypeUnknown]),
        device("virtual", kAudioDeviceTransportTypeVirtual, output: [kAudioStreamTerminalTypeHeadphones]),
        device("aggregate", kAudioDeviceTransportTypeAggregate, output: [kAudioStreamTerminalTypeHeadphones]),
        device("mixed", kAudioDeviceTransportTypeUSB,
               output: [kAudioStreamTerminalTypeHeadphones, kAudioStreamTerminalTypeSpeaker]),
    ])
    func everythingElseIsProcessed(_ output: AudioDevice) {
        #expect(route(output).processing)
    }

    @Test func noOutputDevice() {
        #expect(route(nil, headphones: ["bt": true]) == VoiceRoute(processing: true, inputUID: nil))
    }

    @Test func bluetoothOutputFollowsTheUsersAnswer() {
        let buds = Self.device("bt", kAudioDeviceTransportTypeBluetooth, output: [kAudioStreamTerminalTypeHeadphones])
        let asked = VoiceRoute(processing: true, inputUID: "mic", unsure: VoiceDevice(id: "bt", name: "bt"))
        #expect(route(buds) == asked)
        // Headphones, then the answer changed to loudspeaker; the microphone stays put.
        #expect(route(buds, headphones: ["bt": true]) == VoiceRoute(processing: false, inputUID: "mic"))
        #expect(route(buds, headphones: ["bt": false]) == VoiceRoute(processing: true, inputUID: "mic"))
        #expect(route(buds, headphones: ["other": true]) == asked)
    }

    @Test(arguments: [
        (speakers, true),
        (device("jack", kAudioDeviceTransportTypeBuiltIn, output: [kAudioStreamTerminalTypeHeadphones]), false),
        (device("usb-headphones", kAudioDeviceTransportTypeUSB, output: [0x0302]), false),
        (device("aggregate", kAudioDeviceTransportTypeAggregate, output: [kAudioStreamTerminalTypeHeadphones]), true),
    ])
    func answerIsIgnoredWhereTheDeviceTells(_ output: AudioDevice, processing: Bool) {
        for answer in [true, false] {
            #expect(route(output, headphones: [output.uid: answer])
                    == VoiceRoute(processing: processing, inputUID: nil))
        }
    }

    @Test func bluetoothOutputRecordsFromTheBuiltInMicrophone() {
        let buds = Self.device("bt", kAudioDeviceTransportTypeBluetoothLE, output: [0])
        let jackMic = Self.device("jack-mic", kAudioDeviceTransportTypeBuiltIn,
                                  input: [kAudioStreamTerminalTypeHeadsetMicrophone])
        #expect(route(buds, inputs: [Self.btMic, jackMic, Self.mic], defaultInput: "bt-in").inputUID == "mic")
    }

    @Test func bluetoothDefaultInputIsPassedOver() {
        #expect(route(Self.speakers, inputs: [Self.btMic, Self.mic], defaultInput: "bt-in").inputUID == "mic")
    }

    @Test func macWithoutBuiltInMicrophoneKeepsTheDefault() {
        let buds = Self.device("bt", kAudioDeviceTransportTypeBluetooth, output: [0])
        #expect(route(buds, inputs: [Self.btMic, Self.usbMic], defaultInput: "bt-in").inputUID == nil)
        #expect(route(Self.speakers, inputs: [Self.usbMic], defaultInput: "usb-mic").inputUID == nil)
    }

    @Test func chosenMicrophoneWinsWhilePresent() {
        let buds = Self.device("bt", kAudioDeviceTransportTypeBluetooth, output: [0])
        let inputs = [Self.mic, Self.btMic]
        #expect(route(buds, inputs: inputs, chosen: "bt-in").inputUID == "bt-in")
        #expect(route(buds, inputs: inputs, chosen: "gone").inputUID == "mic")
        #expect(route(Self.speakers, inputs: inputs, chosen: "gone").inputUID == nil)
    }

    @Test(arguments: [
        ("built-in", kAudioDeviceTransportTypeBuiltIn, [0x0201], [], true),
        ("usb-mic", kAudioDeviceTransportTypeUSB, [kAudioStreamTerminalTypeMicrophone], [], true),
        ("usb-headset", kAudioDeviceTransportTypeUSB, [0x0402], [0x0402], true),
        ("interface", kAudioDeviceTransportTypeUSB, [0, 0], [0], false),
        ("untyped-mic", kAudioDeviceTransportTypeUSB, [0], [], true),
        ("unreadable-type", kAudioDeviceTransportTypeUSB, [nil], [0], true),
        ("output-only", kAudioDeviceTransportTypeUSB, [], [0x0302], false),
        ("virtual", kAudioDeviceTransportTypeVirtual, [kAudioStreamTerminalTypeLine], [], false),
        ("aggregate", kAudioDeviceTransportTypeAggregate, [kAudioStreamTerminalTypeMicrophone], [], false),
        ("unknown-transport", kAudioDeviceTransportTypeUnknown, [kAudioStreamTerminalTypeMicrophone], [], false),
        ("continuity", kAudioDeviceTransportTypeContinuityCaptureWireless, [0], [], true),
    ] as [(String, UInt32, [UInt32?], [UInt32], Bool)])
    func microphonesAreTheOnesWebRTCOpens(uid: String, transport: UInt32, input: [UInt32?], output: [UInt32],
                                          expected: Bool) {
        let properties = AudioDeviceProperties(uid: uid, name: uid, transport: transport, inputTerminals: input,
                                               outputTerminals: output, dataSource: nil)
        #expect(properties.isMicrophone == expected)
        #expect(AudioDevice(properties).hasInput == expected)
    }

    @Test func microphoneWebRTCCannotOpenCountsAsAbsent() {
        let buds = Self.device("bt", kAudioDeviceTransportTypeBluetooth, output: [0])
        let virtual = Self.device("virtual", kAudioDeviceTransportTypeVirtual,
                                  input: [kAudioStreamTerminalTypeLine])
        #expect(route(buds, inputs: [virtual, Self.mic], chosen: "virtual").inputUID == "mic")
    }
}
#endif
