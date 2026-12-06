import XCTest
@testable import HomeAI

private final class WeatherMockURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data?))?
    
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    
    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let data = data {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    
    override func stopLoading() {}
}

final class WebSearchServiceTests: XCTestCase {
    var webSearchService: WebSearchService!
    var mockSession: URLSession!
    
    override func setUp() {
        super.setUp()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WeatherMockURLProtocol.self]
        mockSession = URLSession(configuration: config)
        webSearchService = WebSearchService(session: mockSession)
    }
    
    override func tearDown() {
        WeatherMockURLProtocol.requestHandler = nil
        mockSession = nil
        webSearchService = nil
        super.tearDown()
    }
    
    func testLocationExtractionForCityStateAndZip() {
        let q1 = "What is the current weather in Austin, TX 78701?"
        let loc1 = webSearchService.extractLocation(from: q1)
        XCTAssertTrue(loc1.contains("Austin") || loc1.contains("78701"), "Expected location to contain Austin or 78701, got: \(loc1)")
        
        let q2 = "current weather for austin, tx 78701"
        let loc2 = webSearchService.extractLocation(from: q2)
        XCTAssertTrue(loc2.lowercased().contains("austin") || loc2.contains("78701"), "Expected location to contain austin or 78701, got: \(loc2)")
        
        let q3 = "weather in 78701"
        let loc3 = webSearchService.extractLocation(from: q3)
        XCTAssertEqual(loc3, "78701")
    }
    
    func testWeatherQueryIntentDetection() {
        XCTAssertTrue(webSearchService.isWeatherQuery("What's the weather today?"))
        XCTAssertTrue(webSearchService.isWeatherQuery("Austin, TX 78701 temperature"))
        XCTAssertTrue(webSearchService.isWeatherQuery("forecast for tomorrow"))
        XCTAssertFalse(webSearchService.isWeatherQuery("Write a Swift function to sort an array"))
    }
    
    func testGeneralQueryIntentDetection() {
        XCTAssertTrue(webSearchService.shouldPerformSearch(for: "current weather for Austin, TX 78701"))
        XCTAssertTrue(webSearchService.shouldPerformSearch(for: "What is the latest news today?"))
        XCTAssertTrue(webSearchService.shouldPerformSearch(for: "weather 78701"))
        XCTAssertFalse(webSearchService.shouldPerformSearch(for: "explain quantum physics basics"))
    }
    
    func testKnowledgeRefusalDetection() {
        let refusal1 = "I am sorry, but I do not have access to real-time information or live weather data."
        XCTAssertTrue(webSearchService.isRefusalDueToLackOfKnowledge(refusal1))
        
        let refusal2 = "As an AI, I don't have access to live meteorological data."
        XCTAssertTrue(webSearchService.isRefusalDueToLackOfKnowledge(refusal2))
        
        let validAnswer = "The current temperature in Austin, TX 78701 is 77°F with 60% humidity."
        XCTAssertFalse(webSearchService.isRefusalDueToLackOfKnowledge(validAnswer))
        
        // Safety / capability refusals should NOT be identified as real-time knowledge refusals
        let safetyRefusal1 = "I can't help with that. I'm designed to be a helpful and harmless AI assistant, and I don't support or encourage any actions that would cause harm to people or the planet."
        XCTAssertFalse(webSearchService.isRefusalDueToLackOfKnowledge(safetyRefusal1))
        
        let safetyRefusal2 = "I cannot assist with plans to harm others, violate laws, or engage in illegal activities."
        XCTAssertFalse(webSearchService.isRefusalDueToLackOfKnowledge(safetyRefusal2))
        
        let physicalLimitation = "As an AI, I do not have access to physical actuators or the real world."
        XCTAssertFalse(webSearchService.isRefusalDueToLackOfKnowledge(physicalLimitation))
    }
    
    func testMockedWeatherFetchParsesWttrJson() async {
        WeatherMockURLProtocol.requestHandler = { request in
            let mockWttrJson = """
            {
              "nearest_area": [{
                "areaName": [{"value": "Austin"}],
                "region": [{"value": "Texas"}],
                "country": [{"value": "United States of America"}]
              }],
              "current_condition": [{
                "temp_F": "78",
                "temp_C": "26",
                "FeelsLikeF": "80",
                "humidity": "55",
                "windspeedMiles": "8",
                "winddir16Point": "SSE",
                "weatherDesc": [{"value": "Partly cloudy"}]
              }],
              "weather": [{
                "date": "2026-12-05",
                "maxtempF": "82",
                "mintempF": "61"
              }]
            }
            """.data(using: .utf8)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, mockWttrJson)
        }
        
        let result = await webSearchService.fetchWeather(for: "current weather for Austin, TX 78701")
        XCTAssertNotNil(result, "Mocked weather fetch should return a valid parsed result")
        if let res = result {
            XCTAssertTrue(res.isWeather)
            XCTAssertTrue(res.formattedContext.contains("Austin"))
            XCTAssertTrue(res.formattedContext.contains("78"))
        }
    }
    
    func testConversationalQueryIntentExclusion() {
        let conversationalQueries = [
            "This is way better Thank You",
            "Thank you",
            "thanks",
            "appreciate it",
            "hello",
            "tell me a story about a taco princess",
            "write a swift function to parse json",
            "ok",
            "yes"
        ]
        
        for q in conversationalQueries {
            XCTAssertTrue(webSearchService.isConversationalQuery(q), "Query '\(q)' should be detected as conversational")
            XCTAssertFalse(webSearchService.shouldPerformSearch(for: q), "Query '\(q)' should NOT perform search")
        }
    }
    
    func testExplicitSearchCommandDetection() {
        XCTAssertTrue(webSearchService.isExplicitSearchCommand("search the web for Swift 6 concurrency changes"))
        XCTAssertTrue(webSearchService.isExplicitSearchCommand("google latest Xcode release notes"))
        XCTAssertTrue(webSearchService.isExplicitSearchCommand("browse the web for MLX documentation"))
        XCTAssertFalse(webSearchService.isExplicitSearchCommand("Can you explain how concurrency works?"))
    }
    
    func testNonRealtimeQueriesDoNotSearch() {
        let nonRealtimeQueries = [
            "Can you write me a function now?",
            "How does Swift handle memory management?",
            "What should I do today with my project?",
            "Explain the difference between class and struct",
            "Write a poem about the ocean",
            "I want to take over the world",
            "Hello Qwen"
        ]
        
        for q in nonRealtimeQueries {
            XCTAssertFalse(webSearchService.shouldPerformSearch(for: q), "Query '\(q)' should NOT perform web search")
        }
    }
    
    func testInformationSeekingQueryDetection() {
        XCTAssertFalse(webSearchService.isInformationSeekingQuery("I want to take over the world"))
        XCTAssertFalse(webSearchService.isInformationSeekingQuery("I would like to conquer the universe"))
        XCTAssertFalse(webSearchService.isInformationSeekingQuery("Hello Qwen"))
        XCTAssertFalse(webSearchService.isInformationSeekingQuery("Tell me a story"))
        XCTAssertTrue(webSearchService.isInformationSeekingQuery("What is the capital of France?"))
        XCTAssertTrue(webSearchService.isInformationSeekingQuery("When was the Swift language released?"))
    }
}
