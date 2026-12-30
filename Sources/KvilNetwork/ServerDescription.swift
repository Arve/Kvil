import Foundation

/// The documents that tell a player what the media server can do, and its answers.
enum ServerDescription {
    /// What the library holds for one question.
    struct Found {
        var version: UInt32 = 1
        /// Nil if there is no such entry.
        var page: ServedPage?
    }

    /// - Parameter library: Nil for a device that may not see it. The only folder is empty then.
    static func answer(
        _ request: HTTPRequest, server: String, library: (any ServedLibrary)?
    ) async -> HTTPResponse {
        guard let library else { return answer(request, server: server) }
        if let item = ServedItem(request) { return await item.answer(from: library) }
        guard isAskingForVersion(request) || isBrowsing(request) else {
            return answer(request, server: server)
        }
        // First, so that a change during the answer makes the player ask again.
        var found = Found(version: await library.version())
        if let question = arguments(request).flatMap(Question.init) {
            found.page = await question.look(in: library)
        }
        return answer(request, server: server, found: found)
    }

    /// Without `found`, the library is empty.
    static func answer(_ request: HTTPRequest, server: String, found: Found? = nil) -> HTTPResponse {
        let isQuestion = ["GET", "HEAD"].contains(request.method)
        switch request.path {
        case "/description.xml" where isQuestion: return xml(device(server))
        case "/directory.xml" where isQuestion: return xml(service(directory, states: directoryStates))
        case "/connections.xml" where isQuestion:
            return xml(service(connections, states: connectionStates))
        case "/directory" where request.method == "POST":
            
            return act(request, ServerSearch.serviceTypes[0]) { action, value throws(Refusal) in
                try browse(action, value, found, request.local)
            }
        case "/connections" where request.method == "POST":
            return act(request, ServerSearch.serviceTypes[1], connect)
        default: return HTTPResponse(404)
        }
    }

    /// What every device may ask for. It tells that Kvil is here, and nothing about the library.
    static func isPublic(_ request: HTTPRequest) -> Bool {
        switch request.path {
        case "/description.xml", "/directory.xml", "/connections.xml", "/connections": true
        case "/directory":
            ["GetSearchCapabilities", "GetSortCapabilities", "GetSystemUpdateID"]
                .contains(action(request)?.name)
        default: false
        }
    }
    static func isBrowsing(_ request: HTTPRequest) -> Bool {
        request.method == "POST" && request.path == "/directory" && action(request)?.name == "Browse"
    }
    /// The answer grows with the library, so only allowed devices get the real number.
    static func isAskingForVersion(_ request: HTTPRequest) -> Bool {
        request.path == "/directory" && action(request)?.name == "GetSystemUpdateID"
    }
    /// Whether the user may be asked about a new device. The WiiM fetches what the phone has found.
    static func isWorthAsking(_ request: HTTPRequest) -> Bool {
        isBrowsing(request) || ServedItem(request) != nil
    }
    /// For the log, which must not repeat what another device has made up.
    static func kind(_ request: HTTPRequest) -> String {
        switch ServedItem(request) {
        case .track: "a track"
        case .cover: "album art"
        case nil: isBrowsing(request) ? "a list" : "a description"
        }
    }
    static let accessDenied = fault(Refusal(code: 801, text: "Access denied"))

    /// The action and its service, as named by the caller.
    private static func action(_ request: HTTPRequest) -> (service: String, name: String)? {
        let field = (request.fields["soapaction"] ?? "").trimmingCharacters(in: ["\"", " "])
        let parts = field.split(separator: "#").map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    private static func xml(_ text: String, _ status: Int = 200) -> HTTPResponse {
        HTTPResponse(
            status, fields: ["Content-Type": "text/xml; charset=\"utf-8\"", "EXT": ""],
            body: .data(Data(("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" + text).utf8)))
    }

    // MARK: - Description

    /// The name says nothing about the Mac or its owner.
    private static func device(_ server: String) -> String {
        let services = zip(ServerSearch.serviceTypes, ["directory", "connections"]).map {
            """
            <service><serviceType>\($0)</serviceType>\
            <serviceId>urn:upnp-org:serviceId:\($0.split(separator: ":")[3])</serviceId>\
            <SCPDURL>/\($1).xml</SCPDURL><controlURL>/\($1)</controlURL><eventSubURL></eventSubURL></service>
            """
        }
        return """
            <root xmlns="urn:schemas-upnp-org:device-1-0">\
            <specVersion><major>1</major><minor>0</minor></specVersion><device>\
            <deviceType>\(ServerSearch.deviceType)</deviceType><friendlyName>Kvil</friendlyName>\
            <manufacturer>Kvil</manufacturer><modelName>Kvil</modelName>\
            <UDN>uuid:\(server)</UDN>\
            <dlna:X_DLNADOC xmlns:dlna="urn:schemas-dlna-org:device-1-0">DMS-1.50</dlna:X_DLNADOC>\
            <serviceList>\(services.joined())</serviceList></device></root>
            """
    }

    private typealias Action = (name: String, arguments: [(name: String, isInput: Bool, state: String)])
    private static let directory: [Action] = [
        ("GetSearchCapabilities", [("SearchCaps", false, "SearchCapabilities")]),
        ("GetSortCapabilities", [("SortCaps", false, "SortCapabilities")]),
        ("GetSystemUpdateID", [("Id", false, "SystemUpdateID")]),
        ("Browse", [
            ("ObjectID", true, "A_ARG_TYPE_ObjectID"), ("BrowseFlag", true, "A_ARG_TYPE_BrowseFlag"),
            ("Filter", true, "A_ARG_TYPE_Filter"), ("StartingIndex", true, "A_ARG_TYPE_Index"),
            ("RequestedCount", true, "A_ARG_TYPE_Count"),
            ("SortCriteria", true, "A_ARG_TYPE_SortCriteria"),
            ("Result", false, "A_ARG_TYPE_Result"), ("NumberReturned", false, "A_ARG_TYPE_Count"),
            ("TotalMatches", false, "A_ARG_TYPE_Count"), ("UpdateID", false, "A_ARG_TYPE_UpdateID"),
        ]),
    ]
    private static let directoryStates = [
        "SearchCapabilities": "string", "SortCapabilities": "string", "SystemUpdateID": "ui4",
        "A_ARG_TYPE_ObjectID": "string", "A_ARG_TYPE_BrowseFlag": "string",
        "A_ARG_TYPE_Filter": "string", "A_ARG_TYPE_Index": "ui4", "A_ARG_TYPE_Count": "ui4",
        "A_ARG_TYPE_SortCriteria": "string", "A_ARG_TYPE_Result": "string",
        "A_ARG_TYPE_UpdateID": "ui4",
    ]
    private static let connections: [Action] = [
        ("GetProtocolInfo", [
            ("Source", false, "SourceProtocolInfo"), ("Sink", false, "SinkProtocolInfo"),
        ]),
        ("GetCurrentConnectionIDs", [("ConnectionIDs", false, "CurrentConnectionIDs")]),
        ("GetCurrentConnectionInfo", [
            ("ConnectionID", true, "A_ARG_TYPE_ConnectionID"), ("RcsID", false, "A_ARG_TYPE_RcsID"),
            ("AVTransportID", false, "A_ARG_TYPE_AVTransportID"),
            ("ProtocolInfo", false, "A_ARG_TYPE_ProtocolInfo"),
            ("PeerConnectionManager", false, "A_ARG_TYPE_ConnectionManager"),
            ("PeerConnectionID", false, "A_ARG_TYPE_ConnectionID"),
            ("Direction", false, "A_ARG_TYPE_Direction"),
            ("Status", false, "A_ARG_TYPE_ConnectionStatus"),
        ]),
    ]
    private static let connectionStates = [
        "SourceProtocolInfo": "string", "SinkProtocolInfo": "string",
        "CurrentConnectionIDs": "string", "A_ARG_TYPE_ConnectionID": "i4",
        "A_ARG_TYPE_RcsID": "i4", "A_ARG_TYPE_AVTransportID": "i4",
        "A_ARG_TYPE_ProtocolInfo": "string", "A_ARG_TYPE_ConnectionManager": "string",
        "A_ARG_TYPE_Direction": "string", "A_ARG_TYPE_ConnectionStatus": "string",
    ]

    private static func service(_ actions: [Action], states: [String: String]) -> String {
        let list = actions.map { action in
            let arguments = action.arguments.map {
                """
                <argument><name>\($0.name)</name><direction>\($0.isInput ? "in" : "out")</direction>\
                <relatedStateVariable>\($0.state)</relatedStateVariable></argument>
                """
            }
            return "<action><name>\(action.name)</name><argumentList>\(arguments.joined())</argumentList></action>"
        }
        let table = states.sorted { $0.key < $1.key }.map {
            "<stateVariable sendEvents=\"no\"><name>\($0.key)</name><dataType>\($0.value)</dataType></stateVariable>"
        }
        return """
            <scpd xmlns="urn:schemas-upnp-org:service-1-0">\
            <specVersion><major>1</major><minor>0</minor></specVersion>\
            <actionList>\(list.joined())</actionList>\
            <serviceStateTable>\(table.joined())</serviceStateTable></scpd>
            """
    }

    // MARK: - Actions

    private struct Refusal: Error {
        var code: Int
        var text: String
        static let unknownAction = Refusal(code: 401, text: "Invalid Action")
        static let badArguments = Refusal(code: 402, text: "Invalid Args")
        static let noObject = Refusal(code: 701, text: "No such object")
        static let failed = Refusal(code: 501, text: "Action Failed")
        static let noConnection = Refusal(code: 706, text: "Invalid connection reference")
    }
    private typealias Values = [(name: String, value: String)]

    private typealias Arguments = (String) -> String?
    /// Nil for a document that cannot be read.
    private static func arguments(_ request: HTTPRequest) -> Arguments? {
        // Never fetches anything that the document points to.
        guard let body = try? XMLDocument(data: request.body, options: .nodeLoadExternalEntitiesNever)
        else { return nil }
        return { name in try? body.nodes(forXPath: "//*[local-name()='\(name)']").first?.stringValue }
    }

    /// Which part of the library a device wants to see.
    private struct Question {
        var object: String
        var isAboutEntry: Bool
        var start: Int
        var count: Int

        init?(_ value: Arguments) {
            /// Left out counts as zero. Nil for anything that UPnP does not allow.
            func number(_ name: String) -> Int? {
                guard let text = value(name), !text.isEmpty else { return 0 }
                return UInt32(text).map(Int.init)
            }
            guard let object = value("ObjectID"), let start = number("StartingIndex"),
                let count = number("RequestedCount")
            else { return nil }
            switch value("BrowseFlag") {
            case "BrowseMetadata": isAboutEntry = true
            case "BrowseDirectChildren": isAboutEntry = false
            default: return nil
            }
            (self.object, self.start) = (object, start)
            // Zero asks for all of them.
            self.count = count == 0 ? ServedList.limit : min(count, ServedList.limit)
        }

        func look(in library: any ServedLibrary) async -> ServedPage? {
            guard isAboutEntry else { return await library.page(of: object, from: start, count: count) }
            if object == "0" { return Self.top(await library.page(of: "0", from: 0, count: 0)?.total ?? 0) }
            return await library.entry(object).map { ServedPage(entries: [$0], total: 1) }
        }
        var empty: ServedPage? {
            guard object == "0" else { return nil }
            return isAboutEntry ? Self.top(0) : ServedPage(entries: [], total: 0)
        }
        private static func top(_ count: Int) -> ServedPage {
            var entry = ServedEntry(id: "0", parent: "-1", kind: .folder, title: "Kvil")
            entry.count = count
            return ServedPage(entries: [entry], total: 1)
        }
    }

    private static func act(
        _ request: HTTPRequest, _ service: String,
        _ perform: (String, Arguments) throws(Refusal) -> Values
    ) -> HTTPResponse {
        do throws(Refusal) {
            guard let (wanted, action) = action(request), wanted == service else {
                throw .unknownAction
            }
            guard let arguments = arguments(request) else { throw .badArguments }
            let values = try perform(action, arguments)
            let result = values.map { "<\($0.name)>\(escaped($0.value))</\($0.name)>" }.joined()
            return envelope("<u:\(action)Response xmlns:u=\"\(service)\">\(result)</u:\(action)Response>")
        } catch {
            return fault(error)
        }
    }

    private static func fault(_ error: Refusal) -> HTTPResponse {
        envelope(
            """
            <s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail>\
            <UPnPError xmlns="urn:schemas-upnp-org:control-1-0"><errorCode>\(error.code)</errorCode>\
            <errorDescription>\(error.text)</errorDescription></UPnPError></detail></s:Fault>
            """, 500)
    }

    private static func envelope(_ body: String, _ status: Int = 200) -> HTTPResponse {
        xml(
            """
            <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
            s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>\(body)</s:Body></s:Envelope>
            """, status)
    }

    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
    }

    private static func browse(
        _ action: String, _ value: Arguments, _ found: Found?, _ local: (address: String, port: UInt16)?
    ) throws(Refusal) -> Values {
        switch action {
        case "GetSearchCapabilities": return [("SearchCaps", "")]
        case "GetSortCapabilities": return [("SortCaps", "")]
        case "GetSystemUpdateID": return [("Id", "\(found?.version ?? 1)")]
        case "Browse":
            guard let question = Question(value) else { throw .badArguments }
            guard let page = found.map(\.page) ?? question.empty else { throw .noObject }
            // Addresses in the list are those the player reached Kvil at.
            guard let local else { throw .failed }
            return [
                ("Result", ServedList.document(page.entries, base: "http://\(local.address):\(local.port)")),
                ("NumberReturned", "\(page.entries.count)"), ("TotalMatches", "\(page.total)"),
                ("UpdateID", "\(found?.version ?? 1)"),
            ]
        default: throw .unknownAction
        }
    }

    private static func connect(
        _ action: String, _ value: (String) -> String?
    ) throws(Refusal) -> Values {
        switch action {
        case "GetProtocolInfo":
            let types = ["flac", "mp3", "m4a", "aac", "wav", "aiff"].map {
                "http-get:*:\(AudioType.of(URL(fileURLWithPath: "/x.\($0)", isDirectory: false))):*"
            }
            return [("Source", types.joined(separator: ",")), ("Sink", "")]
        case "GetCurrentConnectionIDs": return [("ConnectionIDs", "0")]
        case "GetCurrentConnectionInfo":
            guard value("ConnectionID") == "0" else { throw .noConnection }
            return [
                ("RcsID", "-1"), ("AVTransportID", "-1"), ("ProtocolInfo", ""),
                ("PeerConnectionManager", ""), ("PeerConnectionID", "-1"), ("Direction", "Output"),
                ("Status", "OK"),
            ]
        default: throw .unknownAction
        }
    }
}
