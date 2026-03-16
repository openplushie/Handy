# Remote Whisper Backend — Implementation Spec

## Goal
Add a "Remote Whisper" transcription backend to Handy so audio can be captured locally but transcribed by a remote faster-whisper server over the LAN. This prevents the local PC from freezing during transcription.

## Architecture
```
Handy (Windows PC)                    Unraid Server (192.168.50.2)
┌──────────────────┐                  ┌─────────────────────────┐
│ Mic → VAD → WAV  │ ──HTTP POST──→  │ faster-whisper-server   │
│ (local, lightweight)│               │ GPU: RTX 3090 Ti        │
│                  │ ←── JSON ───── │ Port: 9000              │
│ Paste text       │                  │ Model: large-v3-turbo   │
└──────────────────┘                  └─────────────────────────┘
```

## Remote API Details
The faster-whisper-server exposes an OpenAI-compatible API:
- **Endpoint:** `POST http://<host>:9000/v1/audio/transcriptions`
- **Content-Type:** `multipart/form-data`
- **Fields:**
  - `file`: WAV audio file
  - `model`: model name (e.g. `deepdml/faster-whisper-large-v3-turbo-ct2`)
  - `language`: optional language code (e.g. `en`) or omit for auto-detect
- **Response:** `{ "text": "transcribed text here" }`
- **Health check:** `GET http://<host>:9000/health` → `OK`

## Files to Modify

### 1. `src-tauri/src/settings.rs`
Add new settings to `AppSettings`:
```rust
// New enum for transcription backend
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq, Type)]
#[serde(rename_all = "snake_case")]
pub enum TranscriptionBackend {
    Local,
    Remote,
}

impl Default for TranscriptionBackend {
    fn default() -> Self {
        TranscriptionBackend::Local
    }
}

// Add to AppSettings struct:
#[serde(default)]
pub transcription_backend: TranscriptionBackend,
#[serde(default = "default_remote_whisper_url")]
pub remote_whisper_url: String,
#[serde(default = "default_remote_whisper_model")]  
pub remote_whisper_model: String,

fn default_remote_whisper_url() -> String {
    "http://192.168.50.2:9000".to_string()
}

fn default_remote_whisper_model() -> String {
    "deepdml/faster-whisper-large-v3-turbo-ct2".to_string()
}
```

### 2. `src-tauri/src/remote_transcription.rs` (NEW FILE)
Create a new module for remote transcription:
```rust
// Key function signature:
pub async fn transcribe_remote(
    audio_data: &[u8],      // WAV audio bytes
    url: &str,               // e.g. "http://192.168.50.2:9000"
    model: &str,             // e.g. "deepdml/faster-whisper-large-v3-turbo-ct2"
    language: Option<&str>,  // None = auto-detect
) -> Result<String, String>

// Implementation:
// 1. Build multipart form with audio as "file" field
// 2. POST to {url}/v1/audio/transcriptions
// 3. Parse JSON response for "text" field
// 4. Return transcribed text

// Also add a health check function:
pub async fn check_remote_health(url: &str) -> Result<bool, String>
```

Use `reqwest` (already in Cargo.toml dependencies) with `multipart` feature.

### 3. `src-tauri/src/managers/transcription.rs`
Modify the `transcribe` method:
- Before calling the local whisper engine, check `settings.transcription_backend`
- If `TranscriptionBackend::Remote`:
  - Convert the audio samples to WAV bytes (use `hound` which is already a dependency)
  - Call `remote_transcription::transcribe_remote()` 
  - Return the result directly (skip local model loading entirely)
- If `TranscriptionBackend::Local`:
  - Proceed with existing local transcription logic unchanged

Key insight: the `transcribe()` method receives `&[f32]` audio samples at 16kHz. For the remote path, encode these as a WAV file in memory, then POST it.

### 4. `src-tauri/src/lib.rs`
Add the new module:
```rust
mod remote_transcription;
```

### 5. `src-tauri/Cargo.toml`
Ensure `reqwest` has the `multipart` feature:
```toml
reqwest = { version = "0.12", features = ["json", "stream", "multipart"] }
```

### 6. Frontend Settings UI
In the React frontend (src/ directory), add a settings section:
- "Transcription Backend" toggle: Local / Remote
- "Remote Whisper URL" text input (shown when Remote selected)
- "Remote Whisper Model" text input (shown when Remote selected)  
- "Test Connection" button that calls the health check
- These should be in the existing Settings panel, likely near the model selection area

### 7. `src-tauri/src/commands.rs`
Add Tauri commands:
```rust
#[tauri::command]
async fn test_remote_whisper(url: String) -> Result<bool, String>

#[tauri::command]  
async fn get_remote_whisper_models(url: String) -> Result<Vec<String>, String>
```
These let the frontend test the connection and list available models.

## Important Constraints
- The local transcription path must remain 100% unchanged — this is additive only
- Remote mode should NOT require downloading any Whisper model locally
- When remote mode is selected, model loading/unloading should be skipped entirely
- The remote call should have a reasonable timeout (30s) with clear error messaging
- If the remote server is unreachable, show an error and suggest switching to local mode
- Audio encoding to WAV should be done in memory (no temp files needed)

## Testing
Since we can't build the Tauri app in this environment, focus on:
1. Code compiles (run `cargo check` in src-tauri/ if Rust toolchain available)
2. The remote_transcription module has correct API contract
3. Settings serialize/deserialize correctly
4. Frontend changes render properly

## Notes
- The faster-whisper-server also supports `/v1/models` to list available models
- No authentication needed (LAN-only service)
- The turbo model processes 5s audio chunks in ~150ms on the 3090 Ti
