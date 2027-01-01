// Summaries of long conversations by NemoChonk, again if one fails.
//
// Now and then the model does not stop writing a summary. Pi then waits for all
// 32,768 tokens, about seven minutes, gives up, and starts over at the next message.
// Here a summary may only be as long as a good one needs, and it gets three attempts.
// Low thinking is enough for it and several times faster.
//
// Each summary also takes in the one before, so they grew until none fitted: three
// attempts failed, nothing was compacted, and the next message began with it again.
// So finished work that is saved in a file is shortened to a line.
//
// Pi leaves out what the model thought, and most of what it read. But NemoChonk notes
// what it finds between two steps in its thinking, so its findings were lost: none of
// five numbers that it had found were in the summary. Here they are passed on.
import { compact, type ExtensionAPI } from "@earendil-works/pi-coding-agent";

const ATTEMPTS = 3;
const TOKENS = 12_288;
// In characters, so that a model that thinks in circles cannot fill the request.
const THOUGHT = 4_000;
const ALL_THOUGHTS = 100_000;
const FOCUS = `The parts marked (thinking after ...) are the assistant's own notes. Go through them one by one. They hold results that appear nowhere else.
- A note is about the step named in its brackets. Notes are short: "42. b.txt." after reading a.txt means that a.txt gave 42 and b.txt comes next.
- Keep the user's request, open work and every result that is not saved in a file, with its exact numbers, names and places.
- Tool results were shortened for this summary only, where it says "more characters truncated". The assistant saw them whole. So never call something truncated, unread or not found because of that.
- Say what is done and what is left.
- For finished work saved in a file, give just the path and main result on one line. Apply this to the previous summary too, even if asked to preserve everything. Merge duplicates and drop obsolete details.`;

type Messages = Parameters<typeof compact>[0]["messagesToSummarize"];

// What the model had just done when it thought something, by the time of the message.
// Its notes seldom say so, and results then ended up with the wrong file.
function stepsBefore(entries: { type: string; message?: Messages[number] }[]): Map<number, string> {
	const steps = new Map<number, string>();
	let before = "the request";
	for (const { type, message } of entries) {
		if (type !== "message" || !message) continue;
		if (message.role === "user") before = "the request";
		if (message.role !== "assistant") continue;
		steps.set(message.timestamp, before);
		const calls = message.content.flatMap((part) => {
			if (part.type !== "toolCall") return [];
			const { path, command } = part.arguments;
			const what = String(path ?? command ?? Object.values(part.arguments)[0] ?? "");
			return [`${part.name} ${what.length > 100 ? `...${what.slice(-100)}` : what}`.trim()];
		});
		if (calls.length) before = calls.slice(0, 12).join(", ") + (calls.length > 12 ? " and others" : "");
	}
	return steps;
}

// Turns thinking into text, which Pi does not leave out; the newest first, up to the limit.
function withThoughts(messages: Messages, steps: Map<number, string>, limit: { left: number }): Messages {
	return messages
		.toReversed()
		.map((message) => {
			if (message.role !== "assistant") return message;
			const content = message.content.map((part) => {
				if (part.type !== "thinking" || !part.thinking.trim()) return part;
				let text = part.thinking.trim();
				// Results stand at the beginning, about the last step, or at the end.
				if (text.length > THOUGHT) text = `${text.slice(0, THOUGHT / 4)} [...] ${text.slice((-THOUGHT * 3) / 4)}`;
				text = `(thinking after ${steps.get(message.timestamp) ?? "an earlier step"}) ${text}`;
				if (text.length > limit.left) return part;
				limit.left -= text.length;
				return { type: "text" as const, text };
			});
			return { ...message, content };
		})
		.toReversed();
}

export default function (pi: ExtensionAPI) {
	pi.on("session_before_compact", async ({ preparation, branchEntries, customInstructions, signal }, ctx) => {
		// TODO: Glimmer (provider "local") most likely loses its findings in the same way.
		// Test it with this too; in plain Pi, ai.nix loads this file only in AI mode.
		if (ctx.model?.provider !== "avalon") return;
		const model = {
			...ctx.model,
			maxTokens: TOKENS,
			samplingParams: { ...ctx.model.samplingParams, thinking_budget_tokens: 2000 },
		};
		const limit = { left: ALL_THOUGHTS };
		const steps = stepsBefore(branchEntries);
		// Thoughts about the last results come after the cut. Without them, the summary
		// says that nothing was found there, and the model believes that.
		const cut = branchEntries.findIndex((entry) => entry.id === preparation.firstKeptEntryId);
		const later: Messages = [];
		for (const entry of cut < 0 ? [] : branchEntries.slice(cut)) {
			if (entry.type !== "message" || entry.message.role !== "assistant") continue;
			const content = entry.message.content.filter((part) => part.type === "thinking");
			if (content.length) later.push({ ...entry.message, content });
		}
		const split = preparation.isSplitTurn && preparation.turnPrefixMessages.length > 0;
		const turnPrefixMessages = withThoughts(
			[...preparation.turnPrefixMessages, ...(split ? later : [])], steps, limit,
		);
		const messagesToSummarize = withThoughts(
			[...preparation.messagesToSummarize, ...(split ? [] : later)], steps, limit,
		);
		const full = { ...preparation, turnPrefixMessages, messagesToSummarize };
		let words = "1,800";
		const stream = (...request: Parameters<typeof ctx.modelRegistry.streamSimple>) =>
			ctx.modelRegistry.streamSimple(...request);
		for (let attempt = 1; attempt <= ATTEMPTS; attempt++) {
			if (signal.aborted) return { cancel: true };
			const focus = [FOCUS, `- Write at most ${words} words.`, customInstructions].filter(Boolean).join("\n");
			try {
				const compaction = await compact(full, model, undefined, undefined, focus, signal, "low", stream);
				return signal.aborted ? { cancel: true } : { compaction };
			} catch (error) {
				if (signal.aborted) return { cancel: true };
				const reason = error instanceof Error ? error.message : String(error);
				ctx.ui.notify(`Summary ${attempt} of ${ATTEMPTS} failed: ${reason}`, "warning");
				if (reason.includes("token cap")) words = "1,000";
			}
		}
		// Pi's own attempt would take minutes and most likely fail as well.
		return { cancel: true };
	});
}
