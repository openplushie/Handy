use reqwest::multipart::{Form, Part};
use serde::Deserialize;
use std::io::Cursor;
use std::time::Duration;

const REMOTE_TIMEOUT: Duration = Duration::from_secs(30);

#[derive(Deserialize)]
struct RemoteTranscriptionResponse {
    text: String,
}

#[derive(Deserialize)]
struct RemoteModelsResponse {
    data: Vec<RemoteModel>,
}

#[derive(Deserialize)]
struct RemoteModel {
    id: String,
}

fn normalize_base_url(url: &str) -> String {
    url.trim().trim_end_matches('/').to_string()
}

fn build_client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .timeout(REMOTE_TIMEOUT)
        .build()
        .map_err(|e| format!("Failed to build remote Whisper client: {}", e))
}

fn encode_wav(audio_data: &[f32]) -> Result<Vec<u8>, String> {
    let spec = hound::WavSpec {
        channels: 1,
        sample_rate: 16_000,
        bits_per_sample: 16,
        sample_format: hound::SampleFormat::Int,
    };

    let mut cursor = Cursor::new(Vec::new());
    let mut writer = hound::WavWriter::new(&mut cursor, spec)
        .map_err(|e| format!("Failed to create WAV writer: {}", e))?;

    for sample in audio_data {
        let pcm = (sample.clamp(-1.0, 1.0) * i16::MAX as f32).round() as i16;
        writer
            .write_sample(pcm)
            .map_err(|e| format!("Failed to write WAV sample: {}", e))?;
    }

    writer
        .finalize()
        .map_err(|e| format!("Failed to finalize WAV data: {}", e))?;

    Ok(cursor.into_inner())
}

fn parse_remote_models_response(body: &str) -> Result<Vec<String>, String> {
    let response: RemoteModelsResponse = serde_json::from_str(body)
        .map_err(|e| format!("Failed to parse remote model response: {}", e))?;
    Ok(response.data.into_iter().map(|model| model.id).collect())
}

async fn error_text(response: reqwest::Response) -> String {
    response
        .text()
        .await
        .unwrap_or_else(|_| "Failed to read error response".to_string())
}

pub async fn transcribe_remote(
    audio_data: &[f32],
    url: &str,
    model: &str,
    language: Option<&str>,
) -> Result<String, String> {
    let base_url = normalize_base_url(url);
    let endpoint = format!("{}/v1/audio/transcriptions", base_url);
    let client = build_client()?;
    let wav_bytes = encode_wav(audio_data)?;

    let file_part = Part::bytes(wav_bytes)
        .file_name("audio.wav")
        .mime_str("audio/wav")
        .map_err(|e| format!("Failed to build audio upload: {}", e))?;

    let mut form = Form::new()
        .part("file", file_part)
        .text("model", model.to_string());

    if let Some(language) = language.filter(|value| !value.trim().is_empty()) {
        form = form.text("language", language.to_string());
    }

    let response = client
        .post(endpoint)
        .multipart(form)
        .send()
        .await
        .map_err(|e| format!("Remote Whisper request failed: {}", e))?;

    let status = response.status();
    if !status.is_success() {
        let body = error_text(response).await;
        return Err(format!(
            "Remote Whisper request failed with status {}: {}",
            status, body
        ));
    }

    let transcription: RemoteTranscriptionResponse = response
        .json()
        .await
        .map_err(|e| format!("Failed to parse remote Whisper response: {}", e))?;

    Ok(transcription.text)
}

pub async fn check_remote_health(url: &str) -> Result<bool, String> {
    let base_url = normalize_base_url(url);
    let endpoint = format!("{}/health", base_url);
    let response = build_client()?
        .get(endpoint)
        .send()
        .await
        .map_err(|e| format!("Remote Whisper health check failed: {}", e))?;

    Ok(response.status().is_success())
}

pub async fn get_remote_models(url: &str) -> Result<Vec<String>, String> {
    let base_url = normalize_base_url(url);
    let endpoint = format!("{}/v1/models", base_url);
    let response = build_client()?
        .get(endpoint)
        .send()
        .await
        .map_err(|e| format!("Failed to fetch remote Whisper models: {}", e))?;

    let status = response.status();
    if !status.is_success() {
        let body = error_text(response).await;
        return Err(format!(
            "Failed to fetch remote Whisper models with status {}: {}",
            status, body
        ));
    }

    let body = response
        .text()
        .await
        .map_err(|e| format!("Failed to read remote Whisper models response: {}", e))?;

    parse_remote_models_response(&body)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encode_wav_produces_16khz_mono_pcm() {
        let wav_bytes = encode_wav(&[0.0, 0.5, -0.5]).expect("wav bytes");
        let mut reader = hound::WavReader::new(Cursor::new(wav_bytes)).expect("wav reader");
        let spec = reader.spec();

        assert_eq!(spec.channels, 1);
        assert_eq!(spec.sample_rate, 16_000);
        assert_eq!(spec.bits_per_sample, 16);
        assert_eq!(spec.sample_format, hound::SampleFormat::Int);

        let samples = reader
            .samples::<i16>()
            .collect::<Result<Vec<_>, _>>()
            .expect("pcm samples");
        assert_eq!(samples.len(), 3);
    }

    #[test]
    fn parse_remote_models_response_extracts_ids() {
        let models = parse_remote_models_response(
            r#"{"data":[{"id":"model-a"},{"id":"model-b"}]}"#,
        )
        .expect("models");

        assert_eq!(models, vec!["model-a", "model-b"]);
    }

    #[test]
    fn normalize_base_url_trims_whitespace_and_trailing_slashes() {
        assert_eq!(
            normalize_base_url(" http://localhost:9000/ "),
            "http://localhost:9000"
        );
    }
}
