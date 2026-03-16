import React, { useMemo, useState } from "react";
import { toast } from "sonner";
import { commands, type TranscriptionBackend } from "@/bindings";
import { useSettings } from "../../hooks/useSettings";
import { Button } from "../ui/Button";
import { Input } from "../ui/Input";
import { Select, type SelectOption } from "../ui/Select";
import { SettingContainer } from "../ui/SettingContainer";
import { SettingsGroup } from "../ui/SettingsGroup";

export const RemoteWhisperSettings: React.FC = () => {
  const { settings, updateSetting, isUpdating } = useSettings();
  const [modelOptions, setModelOptions] = useState<string[]>([]);
  const [isTestingConnection, setIsTestingConnection] = useState(false);

  const backend = (settings?.transcription_backend ??
    "local") as TranscriptionBackend;
  const remoteUrl = settings?.remote_whisper_url ?? "";
  const remoteModel = settings?.remote_whisper_model ?? "";

  const backendOptions = useMemo<SelectOption[]>(
    () => [
      { value: "local", label: "Local" },
      { value: "remote", label: "Remote" },
    ],
    [],
  );

  const remoteModelOptions = useMemo<SelectOption[]>(
    () =>
      [...new Set([remoteModel, ...modelOptions].filter(Boolean))].map(
        (value) => ({
          value,
          label: value,
        }),
      ),
    [modelOptions, remoteModel],
  );

  const handleTestConnection = async () => {
    if (!remoteUrl.trim()) {
      toast.error("Enter a Remote Whisper URL first.");
      return;
    }

    setIsTestingConnection(true);

    try {
      const health = await commands.testRemoteWhisper(remoteUrl);
      if (health.status === "error") {
        toast.error(health.error);
        return;
      }

      if (!health.data) {
        toast.error("Remote Whisper server did not report healthy status.");
        return;
      }

      toast.success("Remote Whisper server is reachable.");

      const models = await commands.getRemoteWhisperModels(remoteUrl);
      if (models.status === "ok") {
        setModelOptions(models.data);
      } else {
        toast.error(models.error);
      }
    } catch (error) {
      console.error("Failed to test remote Whisper connection:", error);
      toast.error(String(error));
    } finally {
      setIsTestingConnection(false);
    }
  };

  return (
    <SettingsGroup title="Transcription">
      <SettingContainer
        title="Transcription Backend"
        description="Use Handy's local models or send audio to a remote faster-whisper server."
        descriptionMode="tooltip"
        grouped={true}
      >
        <div className="min-w-[160px]">
          <Select
            value={backend}
            options={backendOptions}
            isClearable={false}
            disabled={isUpdating("transcription_backend")}
            onChange={(value) => {
              if (!value) return;
              void updateSetting(
                "transcription_backend",
                value as TranscriptionBackend,
              );
            }}
          />
        </div>
      </SettingContainer>

      {backend === "remote" && (
        <>
          <SettingContainer
            title="Remote Whisper URL"
            description="Base URL for the remote faster-whisper server."
            descriptionMode="tooltip"
            grouped={true}
            layout="stacked"
          >
            <div className="flex flex-col gap-2 sm:flex-row">
              <Input
                type="text"
                value={remoteUrl}
                onChange={(event) =>
                  void updateSetting("remote_whisper_url", event.target.value)
                }
                placeholder="http://192.168.50.2:9000"
                className="flex-1"
              />
              <Button
                type="button"
                variant="secondary"
                onClick={handleTestConnection}
                disabled={isTestingConnection || isUpdating("remote_whisper_url")}
              >
                {isTestingConnection ? "Testing..." : "Test Connection"}
              </Button>
            </div>
          </SettingContainer>

          <SettingContainer
            title="Remote Whisper Model"
            description="Model ID sent with each remote transcription request."
            descriptionMode="tooltip"
            grouped={true}
            layout="stacked"
          >
            <Select
              value={remoteModel}
              options={remoteModelOptions}
              isCreatable
              isClearable={false}
              disabled={isUpdating("remote_whisper_model")}
              placeholder="Select or enter a remote model"
              formatCreateLabel={(input) => `Use "${input}"`}
              onCreateOption={(value) =>
                void updateSetting("remote_whisper_model", value)
              }
              onChange={(value) => {
                if (!value) return;
                void updateSetting("remote_whisper_model", value);
              }}
            />
          </SettingContainer>
        </>
      )}
    </SettingsGroup>
  );
};
