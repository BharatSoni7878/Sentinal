# Sentinal

Sentinal is a cross-platform Flutter assistant that learns from interactions, remembers user context, supports dynamic commands, and provides optional cloud AI fallback.

## Advanced Architecture

- **Frontend:** Flutter app for Android + Web/Desktop.
- **Core brain:** `AssistantBrain` routes user input to memory, dynamic commands, built-in actions, learned replay, and cloud fallback.
- **Learning layer:** `LearningEngine` stores all interaction outcomes and enables similar-input response reuse.
- **Memory layer:** `MemoryService` stores user identity, preferences, recent messages, conversation history, and command usage frequency.
- **Execution layer:** `AssistantOrchestrator` executes actions safely (open app, call contact, list apps) with platform checks.
- **Command database:** `CommandRepository` stores commands in Hive with dynamic add/edit/delete support from admin panel.
- **Admin mode:** Admin-only control for command management, improvement suggestions, cloud diagnostics, and log visibility.
- **Cloud optional:** Firebase Functions provides secure fallback model inference and health endpoint (no model key in app).

## Safety Model

- User data is stored per device and can be optionally synced with Firebase.
- No raw API keys are embedded in Flutter client code.
- Phone-only actions are blocked on Web/Desktop with safe fallback responses.
- "Self-improvement" does not silently rewrite app code; it creates admin-reviewed suggestions that require explicit approval.

## Local Development

- Install Flutter SDK and run: `flutter pub get`
- Launch app: `flutter run`
- Analyze: `flutter analyze`

## Firebase backend mode

Sentinal now supports secure cloud fallback via Firebase Cloud Functions (no API key in the Flutter app).

### 1) Install and deploy functions

- Install Firebase CLI and login: `npm i -g firebase-tools` then `firebase login`
- Initialize/select project: `firebase use --add`
- Install function deps:
  - `cd functions`
  - `npm install`
- Deploy callable endpoint:
  - `npm run deploy`

This deploys callable function `assistantReply`.

### 1.1) Optional production AI provider (server-side only)

Set environment variables for Functions runtime (never in Flutter app):

- For OpenAI:
  - `AI_PROVIDER=openai`
  - `OPENAI_API_KEY=...`
  - `OPENAI_MODEL=gpt-4o-mini` (optional)
- For Gemini:
  - `AI_PROVIDER=gemini`
  - `GEMINI_API_KEY=...`
  - `GEMINI_MODEL=gemini-1.5-flash` (optional)

If provider settings are missing or fail, the function automatically uses a local safe fallback response.

### 1.2) Health diagnostics callable

Function `assistantHealth` is also deployed for app diagnostics.  
It returns provider readiness status without exposing any secret values.

### 2) Configure Remote Config

Set these keys in Firebase Remote Config:

- `assistant_cloud_fallback_enabled = true`
- `assistant_cloud_function_name = assistantReply`
- `assistant_autoupgrade_enabled = false` (enable only for trusted admin flow)

### 3) Grant admin role (custom claim)

From `functions` directory run:

- `npm run set-admin -- your-user-email@example.com`

Then sign out/in on the app so token claims refresh.
