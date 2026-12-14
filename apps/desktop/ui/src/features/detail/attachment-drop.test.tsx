import { fireEvent, screen, waitFor } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { requestFilePaths } from "@/features/capture";
import { NoteEditor } from "@/features/notes";
import { createMemoryIpc } from "@/test/ipc-mock";
import { renderWithProviders } from "@/test/render";
import { ItemDetailPanel } from "./ItemDetailPanel";

vi.mock("@/features/capture/model/native-paths", () => ({ requestFilePaths: vi.fn() }));

describe("拖入已有事项", () => {
  it.each(["独立详情", "侧栏", "笔记"])("%s 支持同时关联图片和文件并保留草稿", async (view) => {
    const ipc = createMemoryIpc();
    const note = view === "笔记";
    const item = await ipc.quickCreate(note ? "note" : "todo", "原始标题");
    const attach = vi.spyOn(ipc, "attachDroppedFiles");
    renderWithProviders(
      note ? (
        <NoteEditor id={item.id} />
      ) : (
        <ItemDetailPanel id={item.id} standalone={view === "独立详情"} onClose={vi.fn()} />
      ),
      ipc,
    );
    const title = await screen.findByLabelText("标题");
    fireEvent.change(title, { target: { value: "编辑中" } });
    const files = [new File(["a"], "photo.png", { type: "image/png" }), new File(["b"], "doc.pdf")];
    const paths = files.map((file) => "D:/" + file.name);
    vi.mocked(requestFilePaths).mockResolvedValue(paths);
    const dataTransfer = { types: ["Files"], files, dropEffect: "none" };
    expect(fireEvent.dragOver(title, { dataTransfer })).toBe(false);
    expect(dataTransfer.dropEffect).toBe("copy");
    expect(screen.getByText("松开以关联图片或文件")).toBeInTheDocument();
    fireEvent.dragLeave(title, { dataTransfer });
    expect(screen.queryByText("松开以关联图片或文件")).toBeNull();
    fireEvent.dragEnter(title, { dataTransfer });
    fireEvent.drop(title, { dataTransfer });
    expect(await screen.findByText("photo.png")).toBeInTheDocument();
    expect(screen.getByText("doc.pdf")).toBeInTheDocument();
    expect(attach).toHaveBeenCalledWith(item.id, paths);
    expect(title).toHaveValue("编辑中");
    expect(ipc.items).toHaveLength(1);
    fireEvent.drop(title, { dataTransfer });
    await waitFor(() => expect(attach).toHaveBeenCalledTimes(2));
    expect(screen.getAllByText("photo.png")).toHaveLength(1);
  });

  it("文本拖动不拦截，读取不到路径时不写入", async () => {
    const ipc = createMemoryIpc();
    const item = await ipc.quickCreate("todo", "原始标题");
    const attach = vi.spyOn(ipc, "attachDroppedFiles");
    renderWithProviders(<ItemDetailPanel id={item.id} onClose={vi.fn()} />, ipc);
    const title = await screen.findByLabelText("标题");
    expect(fireEvent.dragOver(title, { dataTransfer: { types: ["text/plain"], files: [] } })).toBe(
      true,
    );
    vi.mocked(requestFilePaths).mockResolvedValue(null);
    fireEvent.drop(title, {
      dataTransfer: { types: ["Files"], files: [new File(["a"], "a.txt")] },
    });
    expect(await screen.findByText(/无法读取文件路径/)).toBeInTheDocument();
    expect(attach).not.toHaveBeenCalled();
  });
});
