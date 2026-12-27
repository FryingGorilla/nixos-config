// Summaries of long conversations by NemoChonk, again if one fails.
//
// Now and then the model does not stop writing a summary. Pi then waits for all
// 32,768 tokens, about seven minutes, gives up, and starts over at the next message.
// Here a summary may only be as long as a good one needs, and it gets three attempts.
// Low thinking is enough for it and several times faster.
import { compact, type ExtensionAPI } from "@earendil-works/pi-coding-agent";

const ATTEMPTS = 3;

export default function (pi: ExtensionAPI) {
	pi.on("session_before_compact", async ({ preparation, customInstructions, signal }, ctx) => {
		if (ctx.model?.provider !== "avalon") return;
		const model = {
			...ctx.model,
			maxTokens: 8192,
			samplingParams: { ...ctx.model.samplingParams, thinking_budget_tokens: 2000 },
		};
		const stream = (...request: Parameters<typeof ctx.modelRegistry.streamSimple>) =>
			ctx.modelRegistry.streamSimple(...request);
		for (let attempt = 1; attempt <= ATTEMPTS; attempt++) {
			try {
				return {
					compaction: await compact(
						preparation, model, undefined, undefined, customInstructions, signal, "low", stream,
					),
				};
			} catch (error) {
				if (signal.aborted) return { cancel: true };
				const reason = error instanceof Error ? error.message : String(error);
				ctx.ui.notify(`Summary ${attempt} of ${ATTEMPTS} failed: ${reason}`, "warning");
			}
		}
		// Pi's own attempt would take minutes and most likely fail as well.
		return { cancel: true };
	});
}
