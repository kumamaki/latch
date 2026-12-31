import Foundation
import Testing

@testable import Latch

@Suite
struct LatchProtocolTests {
    private let decoder = JSONDecoder()

    @Test("decodes ping with no args")
    func ping() throws {
        let json = Data(#"{"token":"abc","command":"ping"}"#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        #expect(request.token == "abc")
        guard case .ping = request.command else {
            Issue.record("expected .ping, got \(request.command)")
            return
        }
    }

    @Test("decodes screenshot")
    func screenshot() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"screenshot","args":{"window":"main"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .screenshot(let window, let options) = request.command else {
            Issue.record("expected .screenshot, got \(request.command)")
            return
        }
        #expect(window == "main")
        #expect(options.id == nil)
        #expect(options.presentation == nil)
    }

    @Test("decodes screenshot of one element")
    func screenshotElement() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"screenshot","args":{"window":"main","id":"note.row"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .screenshot(let window, let options) = request.command else {
            Issue.record("expected .screenshot, got \(request.command)")
            return
        }
        #expect(window == "main")
        #expect(options.id == "note.row")
        #expect(options.presentation == nil)
    }

    @Test("decodes screenshot presentation options")
    func screenshotPresentation() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"screenshot","args":{"window":"main","frame":"black","padding":48}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .screenshot(let window, let options) = request.command else {
            Issue.record("expected .screenshot, got \(request.command)")
            return
        }
        #expect(window == "main")
        #expect(options.id == nil)
        #expect(options.presentation?.frameColor == .black)
        #expect(options.presentation?.padding == 48)
    }

    @Test("an empty screenshot id remains explicit")
    func screenshotEmptyElement() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"screenshot","args":{"window":"main","id":""}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .screenshot(_, let options) = request.command else {
            Issue.record("expected .screenshot, got \(request.command)")
            return
        }
        #expect(options.id == "")
    }

    @Test("decodes render with optional scale, frame, padding, and sweep")
    func renderDecodes() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"render","args":{"id":"showroom.specimen","scale":2,"frame":"black","padding":24,"sweep":{"scrub":"showroom.scrub","from":0.4,"to":0.6,"steps":6}}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .render(let id, let options) = request.command else {
            Issue.record("expected .render, got \(request.command)")
            return
        }
        #expect(id == "showroom.specimen")
        #expect(options.scale == 2)
        #expect(options.presentation?.frameColor == .black)
        #expect(options.presentation?.padding == 24)
        #expect(
            options.sweep
                == LatchRenderSweep(scrub: "showroom.scrub", from: 0.4, to: 0.6, steps: 6)
        )
    }

    @Test("render reply encodes path, dimensions, scale, frames, and note")
    func renderEncodes() throws {
        let result = LatchRenderResult(
            path: "/tmp/specimen.png",
            width: 800,
            height: 600,
            scale: 2,
            frames: 6,
            note: LatchRender.renderNote
        )
        let encoded = try JSONEncoder().encode(LatchResponse.success(.render(result)))
        let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        let data = try #require(object?["data"] as? [String: Any])
        #expect(data["path"] as? String == "/tmp/specimen.png")
        #expect(data["width"] as? Int == 800)
        #expect(data["height"] as? Int == 600)
        #expect(data["scale"] as? Double == 2)
        #expect(data["frames"] as? Int == 6)
        #expect(data["note"] as? String == LatchRender.renderNote)
    }

    @Test("decodes axPress with named action")
    func axPressNamed() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"axPress","args":{"id":"row.1","action":"start"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .axPress(let id, let action) = request.command else {
            Issue.record("expected .axPress, got \(request.command)")
            return
        }
        #expect(id == "row.1")
        #expect(action == "start")
    }

    @Test("decodes axDump labeled")
    func axDumpLabeled() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"axDump","args":{"window":"main","labeled":true}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .axDump(let window, let labeled) = request.command else {
            Issue.record("expected .axDump, got \(request.command)")
            return
        }
        #expect(window == "main")
        #expect(labeled)
    }

    @Test("decodes axDismiss with a button title")
    func axDismissNamed() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"axDismiss","args":{"button":"Cancel"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .axDismiss(let button) = request.command else {
            Issue.record("expected .axDismiss, got \(request.command)")
            return
        }
        #expect(button == "Cancel")
    }

    @Test("decodes axDismiss with no args")
    func axDismissDefault() throws {
        let json = Data(#"{"token":"abc","command":"axDismiss"}"#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .axDismiss(let button) = request.command else {
            Issue.record("expected .axDismiss, got \(request.command)")
            return
        }
        #expect(button == nil)
    }

    @Test("decodes mouseClick with a button")
    func mouseClickButton() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"mouseClick","args":{"id":"fetch.row.1","button":"right"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .mouseClick(let id, let button) = request.command else {
            Issue.record("expected .mouseClick, got \(request.command)")
            return
        }
        #expect(id == "fetch.row.1")
        #expect(button == "right")
    }

    @Test("decodes mouseClickPoint with a button")
    func mouseClickPointButton() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"mouseClickPoint","args":{"window":"main","x":12.5,"y":40,"button":"right"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard
            case .mouseClickPoint(let window, let x, let y, let button) =
                request.command
        else {
            Issue.record("expected .mouseClickPoint, got \(request.command)")
            return
        }
        #expect(window == "main")
        #expect(x == 12.5)
        #expect(y == 40)
        #expect(button == "right")
    }

    @Test("decodes mouseDrag between ids")
    func mouseDragIDs() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"mouseDrag","args":{"from":"bin.source","to":"bin.dest"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .mouseDrag(let from, let to) = request.command else {
            Issue.record("expected .mouseDrag, got \(request.command)")
            return
        }
        #expect(from == "bin.source")
        #expect(to == "bin.dest")
    }

    @Test("decodes mouseDragPoint in one window")
    func mouseDragPointSameWindow() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"mouseDragPoint","args":{"window":"main","x":12,"y":40,"toX":80,"toY":40}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard
            case .mouseDragPoint(let window, let x, let y, let toWindow, let toX, let toY) =
                request.command
        else {
            Issue.record("expected .mouseDragPoint, got \(request.command)")
            return
        }
        #expect(window == "main")
        #expect(x == 12)
        #expect(y == 40)
        #expect(toWindow == nil)
        #expect(toX == 80)
        #expect(toY == 40)
    }

    @Test("decodes keyPress with and without modifiers")
    func keyPressDecodes() throws {
        for (json, modifiers) in [
            (
                #"{"token":"abc","command":"keyPress","args":{"window":"main","key":"k","modifiers":["command","shift"]}}"#,
                ["command", "shift"]
            ),
            (#"{"token":"abc","command":"keyPress","args":{"window":"main","key":"escape"}}"#, []),
        ] {
            let request = try decoder.decode(LatchRequest.self, from: Data(json.utf8))
            guard case .keyPress(let window, let key, let decoded) = request.command else {
                Issue.record("expected .keyPress, got \(request.command)")
                return
            }
            #expect(window == "main")
            #expect(["k", "escape"].contains(key))
            #expect(decoded == modifiers)
        }
    }

    @Test("decodes axDrag between ids")
    func axDragIDs() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"axDrag","args":{"from":"bin.source","to":"bin.dest"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .axDrag(let from, let to) = request.command else {
            Issue.record("expected .axDrag, got \(request.command)")
            return
        }
        #expect(from == "bin.source")
        #expect(to == "bin.dest")
    }

    @Test("decodes axDrop text onto an id")
    func axDropText() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"axDrop","args":{"text":"https://example.com/a.zip","to":"bin.dest"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .axDrop(let text, let to) = request.command else {
            Issue.record("expected .axDrop, got \(request.command)")
            return
        }
        #expect(text == "https://example.com/a.zip")
        #expect(to == "bin.dest")
    }

    @Test("decodes mouseDragSession between ids")
    func mouseDragSessionIDs() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"mouseDragSession","args":{"from":"bin.source","to":"bin.dest"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard
            case .mouseDragSession(let from, let to, let allowIntrusiveMouseTakeover) =
                request.command
        else {
            Issue.record("expected .mouseDragSession, got \(request.command)")
            return
        }
        #expect(from == "bin.source")
        #expect(to == "bin.dest")
        #expect(allowIntrusiveMouseTakeover == false)

        let allowedJson = Data(
            #"""
            {"token":"abc","command":"mouseDragSession","args":{"from":"bin.source","to":"bin.dest","allowIntrusiveMouseTakeover":true}}
            """#.utf8)
        let allowedRequest = try decoder.decode(LatchRequest.self, from: allowedJson)
        guard
            case .mouseDragSession(_, _, let explicitAllow) = allowedRequest.command
        else {
            Issue.record("expected .mouseDragSession, got \(allowedRequest.command)")
            return
        }
        #expect(explicitAllow == true)
    }

    @Test("decodes mouseDragSessionPoint in one window")
    func mouseDragSessionPointSameWindow() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"mouseDragSessionPoint","args":{"window":"main","x":12,"y":40,"toX":80,"toY":40}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard
            case .mouseDragSessionPoint(
                let window, let x, let y, let toWindow, let toX, let toY,
                let allowIntrusiveMouseTakeover
            ) =
                request.command
        else {
            Issue.record("expected .mouseDragSessionPoint, got \(request.command)")
            return
        }
        #expect(window == "main")
        #expect(x == 12)
        #expect(y == 40)
        #expect(toWindow == nil)
        #expect(toX == 80)
        #expect(toY == 40)
        #expect(allowIntrusiveMouseTakeover == false)

        let allowedJson = Data(
            #"""
            {"token":"abc","command":"mouseDragSessionPoint","args":{"window":"main","x":12,"y":40,"toX":80,"toY":40,"allowIntrusiveMouseTakeover":true}}
            """#.utf8)
        let allowedRequest = try decoder.decode(LatchRequest.self, from: allowedJson)
        guard
            case .mouseDragSessionPoint(_, _, _, _, _, _, let explicitAllow) =
                allowedRequest.command
        else {
            Issue.record("expected .mouseDragSessionPoint, got \(allowedRequest.command)")
            return
        }
        #expect(explicitAllow == true)
    }

    @Test("decodes mouseClick without a button")
    func mouseClickDefault() throws {
        let json = Data(
            #"{"token":"abc","command":"mouseClick","args":{"id":"row.1","button":""}}"#
                .utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .mouseClick(_, let button) = request.command else {
            Issue.record("expected .mouseClick, got \(request.command)")
            return
        }
        #expect(button == nil)
    }

    @Test("decodes axSet")
    func axSet() throws {
        let json = Data(
            #"""
            {"token":"abc","command":"axSet","args":{"id":"editor.title","value":"Hello"}}
            """#.utf8)
        let request = try decoder.decode(LatchRequest.self, from: json)
        guard case .axSet(let id, let value) = request.command else {
            Issue.record("expected .axSet, got \(request.command)")
            return
        }
        #expect(id == "editor.title")
        #expect(value == "Hello")
    }

    @Test("unknown command is LatchError.unknownCommand")
    func unknownCommand() {
        let json = Data(#"{"token":"abc","command":"explode"}"#.utf8)
        do {
            _ = try decoder.decode(LatchRequest.self, from: json)
            Issue.record("expected decode to throw")
        } catch let error as LatchError {
            guard case .unknownCommand(let name) = error else {
                Issue.record("expected unknownCommand, got \(error)")
                return
            }
            #expect(name == "explode")
        } catch {
            Issue.record("expected LatchError, got \(error)")
        }
    }

    @Test("success envelope encodes ok:true")
    func successEnvelope() throws {
        let data = try JSONEncoder().encode(
            LatchResponse.success(
                .pong(boot: "ready", windows: 1, catalog: 3, display: .asleep)
            )
        )
        let object = try JSONSerialization.jsonObject(with: data)
        let dict = try #require(object as? [String: Any])
        #expect(dict["ok"] as? Bool == true)
        let payload = try #require(dict["data"] as? [String: Any])
        #expect(payload["status"] as? String == "ok")
        #expect(payload["boot"] as? String == "ready")
        #expect(payload["windows"] as? Int == 1)
        #expect(payload["catalog"] as? Int == 3)
        #expect(payload["display"] as? String == "asleep")
    }

    @Test("window status encodes catalogNodes")
    func windowStatusEncodesCatalogNodes() throws {
        let data = try JSONEncoder().encode(
            LatchResponse.success(
                .windows(items: [
                    LatchWindowStatus(
                        name: "onboarding", visible: true, exists: true, catalogNodes: 0)
                ])
            )
        )
        let object = try JSONSerialization.jsonObject(with: data)
        let dict = try #require(object as? [String: Any])
        let payload = try #require(dict["data"] as? [String: Any])
        let items = try #require(payload["items"] as? [[String: Any]])
        #expect(items.count == 1)
        #expect(items[0]["name"] as? String == "onboarding")
        #expect(items[0]["visible"] as? Bool == true)
        #expect(items[0]["exists"] as? Bool == true)
        #expect(items[0]["catalogNodes"] as? Int == 0)
    }

    @Test("catalogCount skips the application root")
    func catalogCountSkipsApplicationRoot() {
        let leaf = LatchAXNode(
            id: "editor.save",
            role: "button",
            title: "Save",
            value: nil,
            enabled: true,
            actions: ["press"],
            frame: .zero,
            children: []
        )
        let window = LatchAXNode(
            id: "window.main",
            role: "window",
            title: "Notes",
            value: nil,
            enabled: true,
            actions: [],
            frame: .zero,
            children: [leaf]
        )
        let root = LatchAXNode(
            id: nil,
            role: "application",
            title: "Notes",
            value: nil,
            enabled: true,
            actions: [],
            frame: .zero,
            children: [window]
        )
        #expect(root.catalogCount == 2)
        #expect(window.catalogCount == 2)
    }

    @Test("axFind decodes the history request, defaulting to off")
    func axFindHistory() throws {
        for (args, wanted) in [
            (#"{"id":"a"}"#, false), (#"{"id":"a","history":true}"#, true),
        ] {
            let json = Data(
                #"{"token":"t","command":"axFind","args":\#(args)}"#.utf8)
            let request = try decoder.decode(LatchRequest.self, from: json)
            guard case .axFind(let id, let history) = request.command else {
                Issue.record("expected .axFind, got \(request.command)")
                return
            }
            #expect(id == "a")
            #expect(history == wanted)
        }
    }

    @Test("axFind reply carries history only when attached")
    func axFindReplyHistory() throws {
        let node = LatchAXNode(
            id: "fetch.row.1", role: "label", title: nil, value: "b", enabled: true,
            actions: [], frame: .zero, children: [])
        let history = LatchHistoryReply(
            now: 90, entries: [.init(at: 40, value: "a"), .init(at: 52, value: "b")])
        func keys(_ data: LatchResponseData) throws -> [String: Any] {
            let encoded = try JSONEncoder().encode(LatchResponse.success(data))
            let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            return try #require(object?["data"] as? [String: Any])
        }

        #expect(try keys(.axNode(node, history: nil))["history"] == nil)
        let reply = try #require(
            try keys(.axNode(node, history: history))["history"] as? [String: Any])
        #expect(reply["now"] as? Int == 90)
        let entries = try #require(reply["entries"] as? [[String: Any]])
        #expect(entries.map { $0["at"] as? Int } == [40, 52])
        #expect(entries.map { $0["value"] as? String } == ["a", "b"])
    }

    @Test("decodes recordStart defaults, options, and recordStop")
    func recordCommandsDecode() throws {
        let defaultJSON = Data(
            #"{"token":"t","command":"recordStart","args":{"window":"main"}}"#.utf8)
        let defaultRequest = try decoder.decode(LatchRequest.self, from: defaultJSON)
        guard case .recordStart(let window, let options) = defaultRequest.command else {
            Issue.record("expected .recordStart, got \(defaultRequest.command)")
            return
        }
        #expect(window == "main")
        #expect(options == LatchRecordOptions())

        let fullJSON = Data(
            #"""
            {"token":"t","command":"recordStart","args":{"window":"main","id":"editor.canvas","fps":15,"scale":1.5,"codec":"hevc"}}
            """#.utf8)
        let fullRequest = try decoder.decode(LatchRequest.self, from: fullJSON)
        guard case .recordStart(let fullWindow, let fullOptions) = fullRequest.command else {
            Issue.record("expected .recordStart, got \(fullRequest.command)")
            return
        }
        #expect(fullWindow == "main")
        #expect(
            fullOptions
                == LatchRecordOptions(id: "editor.canvas", fps: 15, scale: 1.5, codec: .hevc))

        let stopRequest = try decoder.decode(
            LatchRequest.self, from: Data(#"{"token":"t","command":"recordStop"}"#.utf8))
        guard case .recordStop = stopRequest.command else {
            Issue.record("expected .recordStop, got \(stopRequest.command)")
            return
        }
    }
}
