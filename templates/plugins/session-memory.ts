/**
 * Plugin: session-memory — persistência de contexto entre sessões
 *
 * Problema: cada sessão do OpenCode começa "amnésica". E em sessões longas
 * o contexto é compactado, fazendo o agente esquecer onde estava — o maior
 * modo de falha de trabalho agêntico longo.
 *
 * Solução (2 mecanismos):
 *
 *   1. HANDOFF entre sessões. Durante a sessão o plugin acumula os arquivos
 *      editados e os últimos comandos. Quando a sessão fica idle
 *      (event session.idle = agente terminou de responder), grava um resumo
 *      em .opencode/os/memory/last-session.md. A próxima sessão (ou o humano)
 *      lê esse arquivo — o AGENTS.md instrui o agente a consultá-lo.
 *
 *   2. SOBREVIVER À COMPACTAÇÃO. No hook experimental.session.compacting o
 *      plugin re-injeta o handoff no contexto compactado, preservando o
 *      "ground truth" (Anthropic, "Building Effective Agents").
 *
 * Profile (env OS_HOOK_PROFILE): ativo em standard e strict; minimal desliga.
 */

import { existsSync, mkdirSync, writeFileSync, readFileSync } from "node:fs";
import { dirname } from "node:path";

const HANDOFF = ".opencode/os/memory/last-session.md";
const MAX_FILES = 40;
const MAX_CMDS = 15;

function enabled(): boolean {
  return (process.env.OS_HOOK_PROFILE ?? "standard").toLowerCase() !== "minimal";
}

// estado acumulado durante a sessão (vive no processo do plugin)
const touchedFiles = new Set<string>();
const recentCmds: string[] = [];
let sessionStart = new Date().toISOString();

function pushCmd(cmd: string): void {
  const c = cmd.trim().replace(/\s+/g, " ").slice(0, 200);
  if (!c) return;
  recentCmds.push(c);
  while (recentCmds.length > MAX_CMDS) recentCmds.shift();
}

function renderHandoff(): string {
  const files = [...touchedFiles].slice(-MAX_FILES);
  const lines: string[] = [];
  lines.push("# Handoff da última sessão");
  lines.push("");
  lines.push("> Gerado por session-memory. Leia antes de continuar o trabalho.");
  lines.push(`> Início: ${sessionStart} · Atualizado: ${new Date().toISOString()}`);
  lines.push("");
  lines.push("## Arquivos tocados");
  lines.push("");
  if (files.length === 0) {
    lines.push("_(nenhum)_");
  } else {
    for (const f of files) lines.push(`- ${f}`);
  }
  lines.push("");
  lines.push("## Comandos recentes");
  lines.push("");
  if (recentCmds.length === 0) {
    lines.push("_(nenhum)_");
  } else {
    for (const c of recentCmds) lines.push(`- \`${c}\``);
  }
  lines.push("");
  return lines.join("\n");
}

function writeHandoff(): void {
  try {
    if (!existsSync(HANDOFF)) mkdirSync(dirname(HANDOFF), { recursive: true });
    writeFileSync(HANDOFF, renderHandoff());
  } catch {
    /* best-effort */
  }
}

export const sessionMemory = async () => ({
  name: "session-memory",

  // acumula arquivos editados
  "file.edited": async (input: { path?: string; file?: string }) => {
    if (!enabled()) return;
    const p = input.path ?? input.file ?? "";
    if (p && !p.includes(".opencode/os/")) touchedFiles.add(p);
  },

  // acumula comandos de shell (contexto de troubleshooting)
  "tool.execute.before": async (
    input: { name: string },
    output: { args?: { command?: string; filePath?: string; path?: string } }
  ) => {
    if (!enabled()) return;
    if (input.name === "bash" && output.args?.command) {
      pushCmd(output.args.command.toString());
    }
    const fp = output.args?.filePath ?? output.args?.path;
    if (fp && !fp.includes(".opencode/os/")) touchedFiles.add(fp);
  },

  // grava o handoff quando a sessão fica idle
  event: async ({ event }: { event: { type: string } }) => {
    if (!enabled()) return;
    if (event.type === "session.idle") writeHandoff();
  },

  // re-injeta o handoff no contexto ao compactar
  "experimental.session.compacting": async (
    _input: unknown,
    output: { context?: string[]; prompt?: string }
  ) => {
    if (!enabled()) return;
    if (!existsSync(HANDOFF)) return;
    try {
      const digest = readFileSync(HANDOFF, "utf8");
      if (Array.isArray(output.context)) {
        output.context.push(digest);
      } else if (typeof output.prompt === "string") {
        output.prompt += `\n\n${digest}`;
      }
    } catch {
      /* best-effort */
    }
  },
});
