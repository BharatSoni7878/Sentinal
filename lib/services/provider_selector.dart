enum AiProvider { openai, gemini, groq, openrouter }

class ProviderSelector {
  const ProviderSelector();

  AiProvider parse(String raw) {
    final normalized = raw.toLowerCase().trim();
    switch (normalized) {
      case 'openai':
        return AiProvider.openai;
      case 'groq':
        return AiProvider.groq;
      case 'openrouter':
        return AiProvider.openrouter;
      case 'gemini':
      default:
        return AiProvider.gemini;
    }
  }
}
