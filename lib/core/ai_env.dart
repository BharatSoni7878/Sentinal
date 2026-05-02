import '../services/provider_selector.dart';

/// Maps to `.env.example`: only these provider keys are needed for normal cloud AI
/// (`OPENAI_API_KEY`, `GROQ_API_KEY`, `OPENROUTER_API_KEY`, `GEMINI_API_KEY`).
/// Optional: `AI_PROVIDER`, `AI_PROVIDER_ORDER`, per-model vars, `ADMIN_PANEL_PIN`.
/// Optional proxy (not in the minimal template): `AI_PROXY_URL` — when set, keys can live on the server.

/// Fallback order for `AI_PROVIDER=auto` when `AI_PROVIDER_ORDER` is missing from env.
const List<AiProvider> kDefaultAutoProviderOrder = <AiProvider>[
  AiProvider.openai,
  AiProvider.groq,
  AiProvider.openrouter,
  AiProvider.gemini,
];
