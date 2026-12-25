# Brain fixtures

Provider replies in the shapes their documentation gives, written by hand: but for `ollama-*.json` none was recorded
from a live service (the tests never touch the network, and there are no keys here).

- `claude-*.sse`: streams of the Claude Messages API (`2026-10-21`): text with a thinking block, a tool call
  whose input arrives in pieces, a refusal, a stream cut in the middle of an event, an error event mid-stream.
  They also carry an unknown event type and an unknown delta type, which a client must ignore.
- `claude-error-401.json`: the error body of a rejected key.
- `openai-*.json`: chat completions as Gemini's OpenAI-compatible endpoint and Ollama return them: text with a
  `<think>` span, tool calls (one without an id, one with Gemini's thought signature, one with broken
  arguments), and the model list of a local server.
- `ollama-*.json`: a tool call and a text from Ollama's own endpoint, `/api/chat`, as version 0.40.26 sent them.
- `gemini-error-key.json`: how Gemini answers a bad key (status 400, reason `API_KEY_INVALID`).
