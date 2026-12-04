// The names this package's own code and tests used before the client became
// public (0.4.0). Package access only: an app never sees them, so they cannot
// make its own `Configuration`, `Message` or `APIError` ambiguous.

package typealias Configuration = OpenRouterClient.Configuration
package typealias HTTPTransport = OpenRouterHTTPTransport
package typealias APIError = OpenRouterAPIError
package typealias ChatCompletionRequest = OpenRouterChatRequest
package typealias ChatCompletionResponse = OpenRouterChatResponse
package typealias Message = OpenRouterMessage
package typealias MessageContent = OpenRouterMessageContent
package typealias ContentPart = OpenRouterContentPart
package typealias CacheControl = OpenRouterCacheControl
package typealias ToolCall = OpenRouterToolCall
package typealias FunctionCall = OpenRouterToolCall.Function
package typealias ToolDefinition = OpenRouterFunctionTool
package typealias ToolChoice = OpenRouterToolChoice
package typealias ResponseFormat = OpenRouterResponseFormat
package typealias ReasoningConfig = OpenRouterReasoningConfig
package typealias ModelDescriptor = OpenRouterModelDescriptor
