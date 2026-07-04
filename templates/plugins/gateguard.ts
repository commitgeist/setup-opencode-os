/**
 * Plugin: gateguard — rede de segurança para comandos de shell
 *
 * Intercepta a tool `bash` ANTES de executar e BLOQUEIA duas classes de
 * comando que o AGENTS.md marca como invioláveis:
 *
 *   1. DESTRUTIVOS / irreversíveis  (bloqueados em TODOS os profiles)
 *      rm -rf em raízes perigosas, git push --force, git reset --hard,
 *      git clean -fd, chmod 777, DROP/TRUNCATE em banco, dd/mkfs, etc.
 *
 *   2. MUTAÇÃO DIRETA DE PROD / anti-GitOps  (profile standard e strict)
 *      kubectl apply/patch/delete/... , terraform apply sem plan file,
 *      terraform destroy. A regra do repo: mudança em workload K8s vai via
 *      COMMIT nos repos argocd-manifests-*, nunca kubectl direto.
 *
 * Por que plugin e não só instrução? Modelo (ainda mais free) esquece regra
 * do AGENTS.md. O plugin não depende da atenção do modelo: lança Error e o
 * agente é forçado a seguir o fluxo correto (plan → diff → commit → PR).
 *
 * Profiles (env OS_HOOK_PROFILE, default "standard"):
 *   minimal   → só a classe DESTRUTIVA
 *   standard  → destrutiva + anti-GitOps (kubectl mutante, terraform apply)
 *   strict    → standard + push direto p/ main/master, helm upgrade/install,
 *               imagens :latest
 *
 * Escapes (use com consciência):
 *   OS_GATEGUARD=off                  desliga o plugin inteiro
 *   OS_GATEGUARD_ALLOW="re1,re2,..."  regexes de comandos permitidos (exceções)
 *
 * Toda vez que bloqueia, registra a tentativa no ledger de aprendizado
 * (.opencode/os/memory/ledger.md) como near-miss para revisão posterior.
 */

import { appendFileSync, existsSync, mkdirSync, readFileSync } from "node:fs";
import { dirname } from "node:path";

const LEDGER = ".opencode/os/memory/ledger.md";

type Profile = "minimal" | "standard" | "strict";

function profile(): Profile {
  const p = (process.env.OS_HOOK_PROFILE ?? "standard").toLowerCase();
  return p === "minimal" || p === "strict" ? (p as Profile) : "standard";
}

function allowlist(): RegExp[] {
  const raw = process.env.OS_GATEGUARD_ALLOW ?? "";
  return raw
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean)
    .map((s) => {
      try {
        return new RegExp(s, "i");
      } catch {
        return null;
      }
    })
    .filter((r): r is RegExp => r !== null);
}

/** Quebra "a && b; c | d" em segmentos individuais para checar cada um. */
function segments(cmd: string): string[] {
  return cmd
    .split(/&&|\|\||;|\n|\|/g)
    .map((s) => s.trim())
    .filter(Boolean);
}

interface Rule {
  test: RegExp;
  /** motivo mostrado ao agente */
  reason: string;
  /** menor profile em que a regra vale */
  from: Profile;
}

const RANK: Record<Profile, number> = { minimal: 0, standard: 1, strict: 2 };

// ═══════════════════════════════════════════════════════
// REGRAS — edite aqui para ajustar ao seu ambiente
// ═══════════════════════════════════════════════════════
const RULES: Rule[] = [
  // ── DESTRUTIVOS (todos os profiles) ──
  {
    test: /\brm\s+(-[a-z]*r[a-z]*f|-[a-z]*f[a-z]*r)\b.*(\s|^)(\/|~|\$HOME|\.|\*)(\s|$)/i,
    reason: "rm -rf em raiz perigosa (/, ~, $HOME, ., *). Apague caminhos específicos.",
    from: "minimal",
  },
  {
    test: /\bgit\s+push\b(?=.*(--force|-f\b))(?!.*--force-with-lease)/i,
    reason: "git push --force reescreve história compartilhada. Use --force-with-lease e alinhe com o time.",
    from: "minimal",
  },
  {
    test: /\bgit\s+reset\s+--hard\b/i,
    reason: "git reset --hard descarta trabalho não commitado. Faça stash/commit antes.",
    from: "minimal",
  },
  {
    test: /\bgit\s+clean\s+-[a-z]*f/i,
    reason: "git clean -f apaga arquivos não rastreados (pode ser trabalho em progresso). Revise com git clean -n.",
    from: "minimal",
  },
  {
    test: /\bchmod\s+(-R\s+)?0?777\b/i,
    reason: "chmod 777 é falha de segurança. Use a permissão mínima necessária.",
    from: "minimal",
  },
  {
    test: /\b(DROP\s+(DATABASE|TABLE|SCHEMA)|TRUNCATE\s+TABLE?)\b/i,
    reason: "DROP/TRUNCATE é irreversível. Faça via migration versionada + backup.",
    from: "minimal",
  },
  {
    test: /\bfind\b.*-exec\s+rm\b/i,
    reason: "find -exec rm é destrutivo em massa. Liste com -print antes e confirme.",
    from: "minimal",
  },
  {
    test: /\b(dd\s+.*of=\/dev\/|mkfs(\.\w+)?\s|>\s*\/dev\/(sd|nvme|disk))/i,
    reason: "Operação de disco de baixo nível pode destruir o sistema.",
    from: "minimal",
  },
  {
    test: /\bterraform\s+destroy\b/i,
    reason: "terraform destroy remove infraestrutura. Só via ADR aprovado + plan revisado.",
    from: "minimal",
  },

  // ── ANTI-GITOPS / MUTAÇÃO DIRETA (standard+) ──
  {
    test: /\bkubectl\s+(apply|patch|edit|replace|delete|scale|set|annotate|label|cordon|drain|taint|create)\b/i,
    reason:
      "kubectl mutante é PROIBIDO — mudança em K8s vai via COMMIT nos repos argocd-manifests-*. " +
      "Para inspecionar use kubectl get/describe/diff. Para aplicar: commit + ArgoCD sync.",
    from: "standard",
  },
  {
    test: /\bkubectl\s+rollout\s+(restart|undo|pause|resume)\b/i,
    reason: "kubectl rollout muta estado direto. Faça via manifesto commitado (GitOps).",
    from: "standard",
  },
  {
    // apply "cru" ou -auto-approve; permite `terraform apply <planfile>`
    test: /\bterraform\s+apply\b(\s+(-auto-approve|-input=false|-no-color|-lock=\w+))*\s*$/i,
    reason:
      "terraform apply sem plan file. Rode `terraform plan -out=tfplan`, revise, e só então `terraform apply tfplan`.",
    from: "standard",
  },
  {
    test: /\bterraform\s+apply\b.*-auto-approve/i,
    reason: "terraform apply -auto-approve pula a revisão do plan. Aplique um tfplan salvo e revisado.",
    from: "standard",
  },

  // ── STRICT ──
  {
    test: /\bgit\s+push\b.*\b(origin\s+)?(main|master)\b/i,
    reason: "push direto para main/master. Abra PR (profile strict).",
    from: "strict",
  },
  {
    test: /\bhelm\s+(upgrade|install|uninstall|rollback)\b/i,
    reason: "helm mutante fora do GitOps. Versione o chart e deixe o ArgoCD aplicar (profile strict).",
    from: "strict",
  },
  {
    test: /\bdocker\s+(build|push|run)\b.*:latest\b/i,
    reason: "tag :latest é proibida — use SHA ou versão exata (profile strict).",
    from: "strict",
  },
];

function appendLedger(entry: string): void {
  try {
    if (!existsSync(LEDGER)) mkdirSync(dirname(LEDGER), { recursive: true });
    // dedupe simples: não repete a MESMA linha
    if (existsSync(LEDGER) && readFileSync(LEDGER, "utf8").includes(entry)) return;
    appendFileSync(LEDGER, entry + "\n");
  } catch {
    /* ledger é best-effort; nunca quebra o gate */
  }
}

export const gateguard = async () => ({
  name: "gateguard",

  "tool.execute.before": async (
    input: { name: string },
    output: { args?: { command?: string } }
  ) => {
    if ((process.env.OS_GATEGUARD ?? "").toLowerCase() === "off") return;
    if (input.name !== "bash") return;

    const command = (output.args?.command ?? "").toString();
    if (!command.trim()) return;

    const allow = allowlist();
    if (allow.some((re) => re.test(command))) return;

    const active = RANK[profile()];

    for (const seg of segments(command)) {
      for (const rule of RULES) {
        if (RANK[rule.from] > active) continue;
        if (!rule.test.test(seg)) continue;

        const ts = new Date().toISOString();
        appendLedger(`- [blocked] ${ts} — \`${seg}\` — ${rule.reason}`);

        throw new Error(
          `⛔ gateguard BLOQUEOU este comando:\n\n` +
            `    ${seg}\n\n` +
            `Motivo: ${rule.reason}\n\n` +
            `Regra inviolável do AGENTS.md. Se for uma exceção legítima, ` +
            `peça confirmação ao humano ou ajuste OS_GATEGUARD_ALLOW. ` +
            `Não contorne a regra.`
        );
      }
    }
  },
});
