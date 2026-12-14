import { useState } from "react";
import type { DragEvent } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { useTranslation } from "react-i18next";
import { MAX_DRAFT_LINKS, requestFilePaths } from "@/features/capture";
import { ipc } from "@/lib/ipc";
import { queryKeys } from "@/lib/query-keys";
import { reportError } from "@/lib/report-error";
import { useToastStore } from "@/stores/toast-store";

/** 在编辑器处理拖放前只截获文件，正文和日历的文本拖放保持原行为。 */
export function useAttachmentDrop(id: string, enabled: boolean) {
  const { t } = useTranslation();
  const client = useQueryClient();
  const [active, setActive] = useState(false);

  /** 只追加完整解析的一批文件，不修改当前正文草稿。 */
  async function attach(files: File[]) {
    const toast = useToastStore.getState();
    if (files.length > MAX_DRAFT_LINKS) {
      toast.push("error", t("attachments.limit"));
      return;
    }
    const paths = await requestFilePaths(files);
    if (!paths || paths.length !== files.length || paths.some((path) => !path.trim())) {
      toast.push("error", t("attachments.noPath"));
      return;
    }
    const count = await ipc.attachDroppedFiles(id, paths);
    await client.invalidateQueries({ queryKey: queryKeys.itemDetail(id) });
    toast.push(
      count ? "success" : "info",
      count ? t("attachments.added", { count }) : t("attachments.duplicate"),
    );
  }

  /** 拖动中只能读取类型，松手时再取文件。 */
  function detect(event: DragEvent) {
    if (!event.dataTransfer.types.includes("Files")) return;
    event.preventDefault();
    event.stopPropagation();
    event.dataTransfer.dropEffect = enabled ? "copy" : "none";
    setActive(enabled);
  }

  return {
    handlers: {
      onDragEnterCapture: detect,
      onDragOverCapture: detect,
      onDragLeaveCapture(event: DragEvent) {
        if (
          event.relatedTarget instanceof Node &&
          event.currentTarget.contains(event.relatedTarget)
        )
          return;
        setActive(false);
      },
      onDropCapture(event: DragEvent) {
        setActive(false);
        const files = Array.from(event.dataTransfer.files);
        if (!files.length && !event.dataTransfer.types.includes("Files")) return;
        event.preventDefault();
        event.stopPropagation();
        if (enabled) void attach(files).catch(reportError);
      },
    },
    overlay: active && enabled && (
      <div
        role="status"
        className="pointer-events-none absolute inset-2 z-50 grid place-items-center rounded-lg border-2 border-dashed border-primary bg-surface/95 px-4 text-center font-medium text-primary"
      >
        {t("attachments.drop")}
      </div>
    ),
  };
}
