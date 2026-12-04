require("dotenv").config();

const http = require("http");
const { GoogleGenAI } = require("@google/genai");
const OpenAI = require("openai");
const Anthropic = require("@anthropic-ai/sdk");
const PORT = process.env.PORT || 3000;

const apiKey = process.env.GEMINI_API_KEY;

const ai = apiKey ? new GoogleGenAI({ apiKey }) : null;

const openai = process.env.OPENAI_API_KEY
  ? new OpenAI({ apiKey: process.env.OPENAI_API_KEY })
  : null;

const anthropic = process.env.ANTHROPIC_API_KEY
  ? new Anthropic({ apiKey: process.env.ANTHROPIC_API_KEY })
  : null;
const GEMINI_MODEL = process.env.GEMINI_MODEL || "gemini-3.5-flash-lite";

const OPENAI_MODEL = process.env.OPENAI_MODEL || "gpt-6.2-astra";
const ANTHROPIC_MODEL = process.env.ANTHROPIC_MODEL || "claude-sonnet-5";

async function generateOpenAIReply(history, message) {
  const response = await openai.responses.create({
    model: OPENAI_MODEL,
    input: [
      ...history.map(item => ({
        role: item.role === "model" ? "assistant" : "user",
        content: item.parts[0].text
      })),
      { role: "user", content: message }
    ]
  });

  return response.output_text || "JARVIS could not generate a reply.";
}

async function generateClaudeReply(history, message) {
  const response = await anthropic.messages.create({
    model: ANTHROPIC_MODEL,
    max_tokens: 1024,
    messages: [
      ...history.map(item => ({
        role: item.role === "model" ? "assistant" : "user",
        content: item.parts[0].text
      })),
      { role: "user", content: message }
    ]
  });

  return response.content
    .filter(item => item.type === "text")
    .map(item => item.text)
    .join("\n") || "JARVIS could not generate a reply.";
}

async function generateGeminiReply(contents) {
  if (!ai) throw new Error("Gemini API key is not configured.");

  let response;
  let lastError;

  for (let attempt = 1; attempt <= 3; attempt++) {
    try {
      response = await ai.models.generateContent({
        model: GEMINI_MODEL,
        contents: contents
      });
      break;
    } catch (error) {
      lastError = error;
      const temporary = error.status === 503 || error.status === 429 || error.status >= 500;
      if (!temporary || attempt === 3) throw error;
      console.log(`Gemini retry attempt ${attempt + 1}...`);
      await new Promise(resolve => setTimeout(resolve, attempt * 2000));
    }
  }

  if (!response) throw lastError;
  return response.text || "JARVIS could not generate a reply.";
}

const server = http.createServer(async (req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type");
  res.setHeader("Content-Type", "application/json");

  if (req.method === "OPTIONS") {
    res.writeHead(204);
    return res.end();
  }


  // JARVIS 3D model generation
  if (req.method === "POST" && req.url === "/generate-3d") {
    try {
      if (!process.env.THREE_WS_TOKEN) {
        res.writeHead(503);
        return res.end(JSON.stringify({ error: "3D API token is not configured." }));
      }

      let body = "";
      let size = 0;
      for await (const chunk of req) {
        size += chunk.length;
        if (size > 10000) {
          res.writeHead(413);
          return res.end(JSON.stringify({ error: "Request too large." }));
        }
        body += chunk;
      }

      let data;
      try {
        data = JSON.parse(body);
      } catch (parseError) {
        res.writeHead(400);
        return res.end(JSON.stringify({ error: "Invalid JSON request body." }));
      }
      if (!data || typeof data !== "object" || Array.isArray(data) || typeof data.prompt !== "string" || !data.prompt.trim() || data.prompt.length > 2000) {
        res.writeHead(400);
        return res.end(JSON.stringify({ error: "A prompt of 1 to 2000 characters is required." }));
      }

      const upstream = await fetch("https://three.ws/api/3d/generate", {
        method: "POST",
        headers: {
          "Authorization": "Bearer " + process.env.THREE_WS_TOKEN,
          "Content-Type": "application/json"
        },
        body: JSON.stringify({ prompt: data.prompt.trim(), format: "glb" }),
        signal: AbortSignal.timeout(45000)
      });

      const result = await upstream.text();
      res.writeHead(upstream.status);
      return res.end(result);
    } catch (error) {
      console.error("3D generation error:", error.message);
      if (error.name === "TimeoutError" || error.name === "AbortError") {
        res.writeHead(504);
        return res.end(JSON.stringify({ error: "3D generation service timed out." }));
      }
      res.writeHead(500);
      return res.end(JSON.stringify({ error: "JARVIS could not generate the 3D model." }));
    }
  }

  // JARVIS 3D generation status
  if (req.method === "GET" && req.url.startsWith("/generate-3d/status?")) {
    try {
      const requestUrl = new URL(req.url, "http://localhost");
      const job = requestUrl.searchParams.get("job");

      if (!process.env.THREE_WS_TOKEN) {
        res.writeHead(503);
        return res.end(JSON.stringify({ error: "3D API token is not configured." }));
      }

      if (!job || job.length > 4096) {
        res.writeHead(400);
        return res.end(JSON.stringify({ error: "Valid job token is required." }));
      }

      const upstreamUrl = new URL("https://three.ws/api/3d/generate");
      upstreamUrl.searchParams.set("job", job);

      const upstream = await fetch(upstreamUrl, {
        headers: { "Authorization": "Bearer " + process.env.THREE_WS_TOKEN },
        signal: AbortSignal.timeout(45000)
      });
      const result = await upstream.text();
      res.writeHead(upstream.status);
      return res.end(result);
    } catch (error) {
      console.error("3D status error:", error.message);
      if (error.name === "TimeoutError" || error.name === "AbortError") {
        res.writeHead(504);
        return res.end(JSON.stringify({ error: "3D status service timed out." }));
      }
      res.writeHead(500);
      return res.end(JSON.stringify({ error: "Could not check 3D model status." }));
    }
  }

  if (req.method === "GET") {
    res.writeHead(200);
    return res.end(JSON.stringify({
      message: "JARVIS Backend Online"
    }));
  }

  if (req.method === "POST" && req.url === "/chat") {
    try {
      let body = "";
      let bodyBytes = 0;
      let tooLarge = false;

      req.on("data", chunk => {
        if (tooLarge) return;

        bodyBytes += chunk.length;

        if (bodyBytes > 100000) {
          tooLarge = true;
          body = "";
          return;
        }

        body += chunk;
      });

      await new Promise((resolve, reject) => {
        req.on("end", resolve);
        req.on("error", reject);
      });

      if (tooLarge) {
        res.writeHead(413, {
          "Content-Type": "application/json"
        });
        return res.end(JSON.stringify({
          error: "Request body is too large. Maximum size is 100 KB."
        }));
      }

      let data;
      try {
        data = JSON.parse(body);
      } catch (parseError) {
        res.writeHead(400, { "Content-Type": "application/json" });
        return res.end(JSON.stringify({ error: "Invalid JSON request body." }));
      }
      const message = data.message;

      if (typeof message !== "string" || !message.trim()) {
        res.writeHead(400);
        return res.end(JSON.stringify({
          error: "Message is required."
        }));
      }

      const provider = data.provider || "Auto Mode";

      if (!["Auto Mode", "Gemini", "ChatGPT", "Claude"].includes(provider)) {
        res.writeHead(400);
        return res.end(JSON.stringify({
          error: "Invalid AI provider."
        }));
      }

      const history = Array.isArray(data.history)
        ? data.history.slice(-12)
            .filter(item =>
              item &&
              typeof item.text === "string" &&
              item.text.trim() &&
              (item.role === "user" || item.role === "model")
            )
            .map(item => ({
              role: item.role,
              parts: [{ text: item.text.slice(0, 4000) }]
            }))
        : [];

      const contents = [
        ...history,
        {
          role: "user",
          parts: [{ text: message }]
        }
      ];

      // Provider dispatch started
      let reply;

      if (provider === "ChatGPT") {
        if (!openai) {
          res.writeHead(503);
          return res.end(JSON.stringify({
            error: "OpenAI API key is not configured."
          }));
        }
        reply = await generateOpenAIReply(history, message);

      } else if (provider === "Claude") {
        if (!anthropic) {
          res.writeHead(503);
          return res.end(JSON.stringify({
            error: "Anthropic API key is not configured."
          }));
        }
        reply = await generateClaudeReply(history, message);

      } else if (provider === "Gemini") {
        if (!ai) {
          res.writeHead(503);
          return res.end(JSON.stringify({
            error: "Gemini API key is not configured."
          }));
        }
        reply = await generateGeminiReply(contents);

      } else {
        const providers = [
          { name: "Gemini", available: !!ai, generate: () => generateGeminiReply(contents) },
          { name: "ChatGPT", available: !!openai, generate: () => generateOpenAIReply(history, message) },
          { name: "Claude", available: !!anthropic, generate: () => generateClaudeReply(history, message) }
        ];

        let lastProviderError;
        let succeeded = false;

        for (const candidate of providers) {
          if (!candidate.available) continue;

          try {
            reply = await candidate.generate();
            console.log("Auto Mode selected " + candidate.name + ".");
            succeeded = true;
            break;
          } catch (error) {
            lastProviderError = error;
            console.error("Auto Mode " + candidate.name + " failed:", error.message);
          }
        }

        if (!succeeded) {
          if (lastProviderError) throw lastProviderError;
          res.writeHead(503);
          return res.end(JSON.stringify({
            error: "No AI provider is configured for Auto Mode."
          }));
        }
      }

      res.writeHead(200);
      return res.end(JSON.stringify({
        reply: reply
      }));

    } catch (error) {
      console.error("AI provider error:", error.message);
      res.writeHead(500);
      return res.end(JSON.stringify({
        error: "JARVIS AI could not process the request."
      }));
    }
  }

  res.writeHead(404);
  res.end(JSON.stringify({ error: "Not found" }));
});

server.listen(PORT, "0.0.0.0", () => {
  console.log(`JARVIS running on port ${PORT}`);
});

