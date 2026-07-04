/**
 * Plugin: session-learn — continuous learning leve (sem LLM)
 *
 * Ideia roubada do "continuous learning / instincts" do ECC, mas reduzida ao
 * essencial e sem depender de chamada de modelo: em vez de tentar extrair
 * padrões com IA, ele captura EVIDÊNCIA barata e determinística —
 * comandos que FALHARAM — e registra como candidatas a "pegadinha".
 *
 * Fluxo:
 *   1. tool.execute.after em `bash`: se o resultado indica falha
 *      (exit != 0, "command not found", "Error:", etc.), grava uma entrada
 *      no ledger .opencode/os/memory/ledger.md marcada [failure].
 *   2. O comando `/learn` (instalado por este setup) lê o ledger, agrupa,
 *      e ajuda você a PROMOVER as recorrentes para a seção
 *      "Pegadinhas conhecidas" do AGENTS.md.
 *
 * O ledger é compartilhado com o gateguard (que grava [blocked]). Junto, os
 * dois dão um retrato real de near-misses e erros repetidos do time.
 *
 * Profile (env OS_HOOK_PROFILE): ativo em standard e strict; minimal desliga.
 */

import { appendFileSync, existsSync, mkdirSync, readFileSync } from "node:fs";
import { dirname } from "node:path";

const LEDGER = ".opencode/os/memory/ledger.md";

function enabled(): boolean {
  return (process.env.OS_HOOK_PROFILE ?? "standard").toLowerCase() !== "minimal";
}

// sinais de falha no output de um comando
const FAILURE_SIGNALS = [
  /command not found/i,
  /\bno such file or directory\b/i,
  /\bpermission denied\b/i,
  /\b(error|erro)[:\s]/i,
  /\bfailed\b/i,
  /\bfatal\b/i,
  /\bunknown (flag|option|command)\b/i,
  /\bexit (code|status)\s*[1-9]/i,
  /Traceback \(most recent call last\)/,
];

function looksLikeFailure(text: string, exitHint?: number): boolean {
  if (typeof exitHint === "number" && exitHint !== 0) return true;
  return FAILURE_SIGNALS.some((re) => re.test(text));
}

function firstErrorLine(text: string): string {
  const line =
    text
      .split("\n")
      .map((l) => l.trim())
      .find((l) => FAILURE_SIGNALS.some((re) => re.test(l))) ??
    text.split("\n").find((l) => l.trim()) ??
    "";
  return line.slice(0, 200);
}

function appendLedger(entry: string): void {
  try {
    if (!existsSync(LEDGER)) mkdirSync(dirname(LEDGER), { recursive: true });
    if (existsSync(LEDGER) && readFileSync(LEDGER, "utf8").includes(entry)) return;
    appendFileSync(LEDGER, entry + "\n");
  } catch {
    /* best-effort */
  }
}

export const sessionLearn = async () => ({
  name: "session-learn",

  "tool.execute.after": async (
    input: { name: string; args?: { command?: string } },
    output: {
      args?: { command?: string };
      result?: unknown;
      output?: string;
      metadata?: { exit?: number; exitCode?: number };
    }
  ) => {
    if (!enabled()) return;
    if (input.name !== "bash") return;

    const command = (input.args?.command ?? output.args?.command ?? "")
      .toString()
      .trim()
      .replace(/\s+/g, " ")
      .slice(0, 200);
    if (!command) return;

    const resultText = [
      typeof output.output === "string" ? output.output : "",
      typeof output.result === "string" ? output.result : JSON.stringify(output.result ?? ""),
    ].join("\n");

    const exitHint = output.metadata?.exit ?? output.metadata?.exitCode;
    if (!looksLikeFailure(resultText, exitHint)) return;

    const ts = new Date().toISOString();
    const err = firstErrorLine(resultText);
    appendLedger(`- [failure] ${ts} — \`${command}\` — ${err}`);
  },
});
