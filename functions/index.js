const {onCall, HttpsError} = require("firebase-functions/v2/https");
const logger = require("firebase-functions/logger");

const SAFE_FALLBACKS = [
  "I am here with you. Tell me what you want help with.",
  "I can help with tasks, app actions, or quick guidance. What should we do?",
  "I am listening. Share the next step and I will assist.",
];

/**
 * Callable function used by Flutter `AiGateway`.
 * Request payload: { input: string }
 * Response payload: { response: string, source: string }
 */
exports.assistantReply = onCall(
    {
      region: "asia-south1",
      timeoutSeconds: 30,
      memory: "256MiB",
    },
    async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Sign-in required.");
      }

      const rawInput = request.data && typeof request.data.input === "string" ?
        request.data.input : "";
      const input = rawInput.trim();
      if (!input) {
        throw new HttpsError("invalid-argument", "Input text is required.");
      }

      // Try cloud provider first (server-side secrets only), then safe local fallback.
      const recentHistory = Array.isArray(request.data?.recentHistory) ?
        request.data.recentHistory.slice(0, 12) : [];
      const userName = typeof request.data?.userName === "string" ?
        request.data.userName.trim() : "";
      const providerResponse = await askCloudProvider(input, {
        recentHistory,
        userName,
      });
      const response = providerResponse || buildResponse(input);
      logger.info("assistantReply served", {
        uid: request.auth.uid,
        inputLength: input.length,
        cloudUsed: Boolean(providerResponse),
      });

      return {
        response,
        source: "cloud_function_stub",
      };
    },
);

/**
 * Health/debug callable for app-side diagnostics.
 * Does not expose secrets, only configuration state.
 */
exports.assistantHealth = onCall(
    {
      region: "asia-south1",
      timeoutSeconds: 15,
      memory: "128MiB",
    },
    async (request) => {
      if (!request.auth) {
        throw new HttpsError("unauthenticated", "Sign-in required.");
      }

      const provider = (process.env.AI_PROVIDER || "").trim().toLowerCase();
      const hasOpenAiKey = Boolean((process.env.OPENAI_API_KEY || "").trim());
      const hasGeminiKey = Boolean((process.env.GEMINI_API_KEY || "").trim());
      const providerReady =
        (provider === "openai" && hasOpenAiKey) ||
        (provider === "gemini" && hasGeminiKey);

      return {
        ok: true,
        provider: provider || "none",
        providerReady,
        fallbackEnabled: true,
        availableProviders: {
          openaiConfigured: hasOpenAiKey,
          geminiConfigured: hasGeminiKey,
        },
      };
    },
);

async function askCloudProvider(input, context = {}) {
  const provider = (process.env.AI_PROVIDER || "").trim().toLowerCase();
  if (provider === "openai") {
    return askOpenAi(input, context);
  }
  if (provider === "gemini") {
    return askGemini(input, context);
  }
  return null;
}

async function askOpenAi(input, context = {}) {
  const apiKey = process.env.OPENAI_API_KEY;
  const model = process.env.OPENAI_MODEL || "gpt-4o-mini";
  if (!apiKey) return null;

  try {
    const historyText = formatRecentHistory(context.recentHistory || []);
    const personalization = context.userName ?
      `User's name is ${context.userName}. Use it naturally when helpful.` :
      "User name is unknown.";
    const res = await fetch("https://api.openai.com/v1/chat/completions", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Authorization": `Bearer ${apiKey}`,
      },
      body: JSON.stringify({
        model,
        temperature: 0.5,
        messages: [
          {
            role: "system",
            content: [
              "You are Sentinal, an accurate and warm AI assistant.",
              "Give practical, specific answers with short steps when useful.",
              "If user is emotional, respond with empathy first.",
              "Do not invent facts. Ask one clarifying question when needed.",
              personalization,
              `Recent conversation:\n${historyText}`,
            ].join("\n"),
          },
          {role: "user", content: input},
        ],
      }),
    });
    if (!res.ok) return null;
    const data = await res.json();
    const text = data?.choices?.[0]?.message?.content;
    if (typeof text !== "string") return null;
    const cleaned = text.trim();
    return cleaned || null;
  } catch (_) {
    return null;
  }
}

async function askGemini(input, context = {}) {
  const apiKey = process.env.GEMINI_API_KEY;
  const model = process.env.GEMINI_MODEL || "gemini-1.5-flash";
  if (!apiKey) return null;

  try {
    const historyText = formatRecentHistory(context.recentHistory || []);
    const personalization = context.userName ?
      `User's name is ${context.userName}. Use it naturally when helpful.` :
      "User name is unknown.";
    const res = await fetch(
        `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`,
        {
          method: "POST",
          headers: {"Content-Type": "application/json"},
          body: JSON.stringify({
            generationConfig: {temperature: 0.5},
            contents: [
              {
                role: "user",
                parts: [{text: [
                  "You are Sentinal, an accurate and warm AI assistant.",
                  "Give practical, specific answers with short steps when useful.",
                  "If user is emotional, respond with empathy first.",
                  "Do not invent facts. Ask one clarifying question when needed.",
                  personalization,
                  `Recent conversation:\n${historyText}`,
                  `User: ${input}`,
                ].join("\n\n")}],
              },
            ],
          }),
        },
    );
    if (!res.ok) return null;
    const data = await res.json();
    const text = data?.candidates?.[0]?.content?.parts?.[0]?.text;
    if (typeof text !== "string") return null;
    const cleaned = text.trim();
    return cleaned || null;
  } catch (_) {
    return null;
  }
}

function buildResponse(input) {
  const text = input.toLowerCase();

  if (text.includes("scared") || text.includes("afraid")) {
    return "You are not alone. Take a slow breath. If you want, I can guide you step by step.";
  }
  if (text.includes("help")) {
    return "I can help with voice commands, app actions, and quick responses. Say your next command.";
  }
  if (text.includes("who are you")) {
    return "I am Sentinal cloud assistant mode, connected securely through Firebase.";
  }

  const index = Math.abs(hashCode(text)) % SAFE_FALLBACKS.length;
  return SAFE_FALLBACKS[index];
}

function formatRecentHistory(entries) {
  if (!Array.isArray(entries) || entries.length === 0) return "(none)";
  const lines = [];
  for (const entry of entries.slice(0, 12)) {
    const userInput = typeof entry?.userInput === "string" ? entry.userInput.trim() : "";
    const assistantResponse = typeof entry?.assistantResponse === "string" ?
      entry.assistantResponse.trim() : "";
    if (!userInput && !assistantResponse) continue;
    lines.push(`User: ${userInput}`);
    lines.push(`Assistant: ${assistantResponse}`);
  }
  return lines.length ? lines.join("\n") : "(none)";
}

function hashCode(value) {
  let hash = 0;
  for (let i = 0; i < value.length; i += 1) {
    hash = ((hash << 5) - hash) + value.charCodeAt(i);
    hash |= 0;
  }
  return hash;
}
