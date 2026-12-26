const { execFile } = require("child_process");
const vscode = require("vscode");

async function write(sourceControl, backend) {
  const git = vscode.extensions.getExtension("vscode.git").exports.getAPI(1);
  // The button passes the repository it belongs to; the command palette does not.
  const clicked = sourceControl?.rootUri?.toString();
  const active = vscode.window.activeTextEditor?.document.uri;
  const repository = git.repositories.find((r) => r.rootUri.toString() === clicked)
    ?? (active && git.getRepository(active)) ?? git.repositories[0];
  if (!repository) return vscode.window.showErrorMessage("No Git repository is open.");

  await vscode.window.withProgress({
    location: vscode.ProgressLocation.Notification,
    title: `Writing a commit message (${backend})`,
    cancellable: true,
  }, (_, cancelled) => new Promise((resolve) => {
    const child = execFile("commit-message", [backend], { cwd: repository.rootUri.fsPath },
      (error, message, errors) => {
        if (!error) repository.inputBox.value = message.trimEnd();
        else if (!cancelled.isCancellationRequested) vscode.window.showErrorMessage(errors.trim() || error.message);
        resolve();
      });
    cancelled.onCancellationRequested(() => child.kill());
  }));
}

exports.activate = (context) => {
  const backend = () => vscode.workspace.getConfiguration("commitMessage").get("backend");
  context.subscriptions.push(
    vscode.commands.registerCommand("commitMessage.write", (sourceControl) => write(sourceControl, backend())),
    vscode.commands.registerCommand("commitMessage.writeWith", async (sourceControl) => {
      const choice = await vscode.window.showQuickPick(["local", "claude", "codex"]);
      if (choice) await write(sourceControl, choice);
    }),
  );
};
