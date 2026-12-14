import { describe, expect, it, vi } from "vitest";
import { requestFilePaths } from "./native-paths";

type Reply = { payload: { id: string; paths: string[] } };
const listen = vi.hoisted(() =>
  vi.fn<(event: string, receive: (reply: Reply) => void) => Promise<() => void>>(),
);
vi.mock("@tauri-apps/api/window", () => ({ getCurrentWindow: () => ({ listen }) }));

describe("requestFilePaths", () => {
  it("只接收当前窗口和当前请求的路径，完成后移除监听", async () => {
    const stop = vi.fn();
    listen.mockResolvedValue(stop);
    const files = [new File(["x"], "a.png")];
    const paths = ["D:/a.png"];
    const result = await requestFilePaths(files, {
      postMessageWithAdditionalObjects(message, objects) {
        expect(objects).toEqual(files);
        const receive = listen.mock.lastCall?.[1];
        receive?.({ payload: { id: "other", paths: ["D:/b.png"] } });
        receive?.({ payload: { id: message.slice("asterjot:drop-files:".length), paths } });
      },
    });
    expect(result).toEqual(paths);
    expect(stop).toHaveBeenCalledOnce();
  });

  it("不在 WebView2 里（没有消息桥）时返回 null", async () => {
    expect(await requestFilePaths([new File(["x"], "a.txt")], null)).toBeNull();
    expect(await requestFilePaths([new File(["x"], "a.txt")], {})).toBeNull();
  });

  it("没有文件时不发消息", async () => {
    const post = vi.fn();
    expect(await requestFilePaths([], { postMessageWithAdditionalObjects: post })).toBeNull();
    expect(post).not.toHaveBeenCalled();
  });
});
