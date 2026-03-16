import React from "react";
import { useTranslation } from "react-i18next";
import { SettingsGroup } from "../../ui/SettingsGroup";
import { LanguageSelector } from "../LanguageSelector";
import { TranslateToEnglish } from "../TranslateToEnglish";
import { useSettings } from "../../../hooks/useSettings";
import { useModelStore } from "../../../stores/modelStore";
import type { ModelInfo } from "@/bindings";

export const ModelSettingsCard: React.FC = () => {
  const { t } = useTranslation();
  const { settings } = useSettings();
  const { currentModel, models } = useModelStore();

  const currentModelInfo = models.find((m: ModelInfo) => m.id === currentModel);
  const isRemoteBackend = settings?.transcription_backend === "remote";

  const supportsLanguageSelection = isRemoteBackend
    ? true
    : (currentModelInfo?.supports_language_selection ?? false);
  const supportsTranslation = isRemoteBackend
    ? false
    : (currentModelInfo?.supports_translation ?? false);
  const hasAnySettings = supportsLanguageSelection || supportsTranslation;

  const title = isRemoteBackend
    ? "Remote transcription settings"
    : currentModelInfo
      ? t("settings.modelSettings.title", {
          model: currentModelInfo.name,
        })
      : "";

  const supportedLanguages = isRemoteBackend
    ? undefined
    : currentModelInfo?.supported_languages;

  // Don't render anything if no settings are available for the current backend
  if ((!isRemoteBackend && (!currentModel || !currentModelInfo)) || !hasAnySettings) {
    return null;
  }

  return (
    <SettingsGroup title={title}>
      {supportsLanguageSelection && (
        <LanguageSelector
          descriptionMode="tooltip"
          grouped={true}
          supportedLanguages={supportedLanguages}
        />
      )}
      {supportsTranslation && (
        <TranslateToEnglish descriptionMode="tooltip" grouped={true} />
      )}
    </SettingsGroup>
  );
};
