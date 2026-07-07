#!/usr/bin/env bash
# shellcheck disable=SC2016  # single quotes intencionais ($schema literal)
set -euo pipefail

# ═════════════════════════════════════════════════════════
# setup-opencode-os — a camada "sistema operacional" do agente
#
# Instala 3 plugins (gateguard, session-memory, session-learn), agentes
# de DevOps, commands (/learn, /recall, /new-adr) e gera opencode.json +
# AGENTS.md com a seção da camada OS.
#
# Uso:
#   ./setup.sh                      # interativo
#   ./setup.sh --answers ans.env    # não-interativo (CI / padronização)
#   ./setup.sh --help
# ═════════════════════════════════════════════════════════

VERSION="1.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TPL_DIR="$SCRIPT_DIR/templates"

if [[ -t 1 ]]; then
  RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; CYAN=$'\033[0;36m'; YELLOW=$'\033[1;33m'; NC=$'\033[0m'
else
  RED=""; GREEN=""; CYAN=""; YELLOW=""; NC=""
fi

info() { echo "${CYAN}[setup]${NC} $*"; }
ok()   { echo "${GREEN}[ok]${NC}   $*"; }
warn() { echo "${YELLOW}[warn]${NC} $*" >&2; }
err()  { echo "${RED}[err]${NC}  $*" >&2; }

usage() {
  cat <<'EOF'
setup-opencode-os

Uso:
  ./setup.sh                     Modo interativo (wizard)
  ./setup.sh --answers FILE      Modo não-interativo: lê respostas de FILE
  ./setup.sh --help              Esta ajuda

Variáveis aceitas no arquivo de respostas (ver answers.env.example):
  SCOPE, CLOUDS, CICD, AZDO_ORG, AWS_REGION, IAC, USE_K8S,
  AGENTS, OS_HOOK_PROFILE,
  MODEL_TIER, MODEL_PLANNER, MODEL_EXECUTOR, MODEL_REVIEWER
EOF
}

# ── guarda de versão do bash (namerefs exigem 4.3+) ──
if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 3) )); then
  err "bash >= 4.3 necessário (este é ${BASH_VERSION}). No macOS: brew install bash"
  exit 1
fi

# ── parse de argumentos ──
NON_INTERACTIVE=0
ANSWERS_FILE=""
while (( $# )); do
  case "$1" in
    --answers) ANSWERS_FILE="${2:?--answers exige um arquivo}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) err "Flag desconhecida: $1"; usage; exit 1 ;;
  esac
done

if [[ -n "$ANSWERS_FILE" ]]; then
  [[ -f "$ANSWERS_FILE" ]] || { err "Arquivo de respostas não encontrado: $ANSWERS_FILE"; exit 1; }
  # shellcheck source=/dev/null
  source "$ANSWERS_FILE"
  NON_INTERACTIVE=1
  info "Modo não-interativo: $ANSWERS_FILE"
fi

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || { err "Dependência ausente: $1 — $2"; exit 1; }
}
require_cmd jq "instale: apt install jq | brew install jq"
[[ -d "$TPL_DIR" ]] || { err "templates/ não encontrado ao lado do script"; exit 1; }

# ═════════════════════════════════════════════════════════
# Helpers de pergunta (prompts vão para STDERR)
# ═════════════════════════════════════════════════════════
ask() {
  local var="$1" prompt="$2" default="$3" current answer
  current="${!var:-}"
  if (( NON_INTERACTIVE )); then echo "${current:-$default}"; return; fi
  read -r -p "${CYAN}?${NC} ${prompt} [${default}]: " answer
  echo "${answer:-$default}"
}

pick() {
  local var="$1" prompt="$2" options="$3" current
  current="${!var:-}"
  if (( NON_INTERACTIVE )); then echo "${current:-${options%%,*}}"; return; fi
  local opts=() opt
  IFS=',' read -ra opts <<< "$options"
  echo "${CYAN}?${NC} ${prompt}" >&2
  select opt in "${opts[@]}"; do
    [[ -n "${opt:-}" ]] && { echo "$opt"; break; }
  done
}

multiselect() {
  local var="$1" prompt="$2" options="$3"
  local -n __ms_out="$4"
  local current="${!var:-}"
  __ms_out=()
  if (( NON_INTERACTIVE )); then
    if [[ -n "$current" ]]; then
      local piece i=0
      IFS=',' read -ra __ms_out <<< "$current"
      for piece in "${__ms_out[@]}"; do
        __ms_out[i]="$(echo "$piece" | xargs)"; ((i++)) || true
      done
    fi
    return
  fi
  local opts=() raw picks=() p i
  IFS=',' read -ra opts <<< "$options"
  echo "${CYAN}?${NC} ${prompt}" >&2
  echo "  (números separados por vírgula, ex: 1,3 — Enter vazio = nenhum)" >&2
  for i in "${!opts[@]}"; do echo "  $((i+1))) ${opts[$i]}" >&2; done
  read -r -p "Escolha: " raw
  [[ -z "$raw" ]] && return
  IFS=',' read -ra picks <<< "$raw"
  for p in "${picks[@]}"; do
    p="${p// /}"
    if [[ "$p" =~ ^[0-9]+$ ]] && (( p >= 1 && p <= ${#opts[@]} )); then
      __ms_out+=("${opts[$((p-1))]}")
    fi
  done
}

has() {
  local needle="$1"; shift
  local x
  for x in "$@"; do [[ "$x" == "$needle" ]] && return 0; done
  return 1
}

backup_if_exists() {
  local target="$1"
  if [[ -e "$target" ]]; then
    local bak
    bak="${target}.bak.$(date +%Y%m%d%H%M%S)"
    cp -a "$target" "$bak"
    warn "Existente preservado: $bak"
  fi
}

# ═════════════════════════════════════════════════════════
# 1. ESCOPO
# ═════════════════════════════════════════════════════════
echo ""
echo "${CYAN}╔══════════════════════════════════════╗${NC}"
echo "${CYAN}║    setup-opencode-os  v${VERSION}          ║${NC}"
echo "${CYAN}║    a camada OS do agente             ║${NC}"
echo "${CYAN}╚══════════════════════════════════════╝${NC}"
echo ""

SCOPE="$(pick SCOPE "Instalação local (repo atual) ou global (~/.config/opencode)?" "local,global")"

if [[ "$SCOPE" == "global" ]]; then
  TARGET="$HOME/.config/opencode"
  CONFIG_FILE="$TARGET/opencode.json"
  AGENTS_MD="$TARGET/AGENTS.md"
  AGENTS_DIR="$TARGET/agents"
  COMMANDS_DIR="$TARGET/commands"
  PLUGINS_DIR="$TARGET/plugins"
  DOCS_DIR="$TARGET/docs"
  ADR_DIR=""
  OS_DIR="$TARGET/os/memory"
else
  TARGET="$(pwd)"
  CONFIG_FILE="$TARGET/opencode.json"
  AGENTS_MD="$TARGET/AGENTS.md"
  AGENTS_DIR="$TARGET/.opencode/agents"
  COMMANDS_DIR="$TARGET/.opencode/commands"
  PLUGINS_DIR="$TARGET/.opencode/plugins"
  DOCS_DIR="$TARGET/docs"
  ADR_DIR="$TARGET/docs/adr"
  OS_DIR="$TARGET/.opencode/os/memory"
fi
mkdir -p "$AGENTS_DIR" "$COMMANDS_DIR" "$PLUGINS_DIR" "$DOCS_DIR" "$OS_DIR"
[[ -n "$ADR_DIR" ]] && mkdir -p "$ADR_DIR"
info "Destino: $TARGET"

# ═════════════════════════════════════════════════════════
# 2. STACK (para os MCPs)
# ═════════════════════════════════════════════════════════
echo ""; echo "${YELLOW}--- Cloud ---${NC}"
clouds=()
multiselect CLOUDS "Quais clouds você usa?" "AWS,Azure,GCP" clouds
AWS_REGION="${AWS_REGION:-us-east-1}"
if has AWS "${clouds[@]:-}"; then
  AWS_REGION="$(ask AWS_REGION "Região AWS padrão" "us-east-1")"
fi

echo ""; echo "${YELLOW}--- CI/CD ---${NC}"
CICD="$(pick CICD "Qual CI/CD?" "Azure Pipelines,GitHub Actions,GitLab CI,Nenhum")"
AZDO_ORG="${AZDO_ORG:-}"
if [[ "$CICD" == "Azure Pipelines" ]]; then
  AZDO_ORG="$(ask AZDO_ORG "Organização do Azure DevOps" "minhaorg")"
fi

echo ""; echo "${YELLOW}--- IaC ---${NC}"
IAC="$(pick IAC "Qual IaC?" "Terraform,Pulumi,CloudFormation,Nenhum")"

echo ""; echo "${YELLOW}--- Kubernetes ---${NC}"
USE_K8S="$(pick USE_K8S "Usa Kubernetes?" "Sim,Não")"

# ═════════════════════════════════════════════════════════
# 3. HOOK PROFILE (o coração deste setup)
# ═════════════════════════════════════════════════════════
echo ""; echo "${YELLOW}--- Hook profile da camada OS ---${NC}"
if (( ! NON_INTERACTIVE )); then
  echo "  minimal  = gateguard só bloqueia destrutivos; memory/learn OFF" >&2
  echo "  standard = destrutivos + anti-GitOps (kubectl apply, terraform apply); memory/learn ON" >&2
  echo "  strict   = standard + push p/ main, helm, tag :latest" >&2
fi
OS_HOOK_PROFILE="$(pick OS_HOOK_PROFILE "Profile padrão dos hooks" "standard,minimal,strict")"

# ═════════════════════════════════════════════════════════
# 4. MODELOS
# ═════════════════════════════════════════════════════════
echo ""; echo "${YELLOW}--- Modelos ---${NC}"
MODEL_TIER="$(pick MODEL_TIER "Como você acessa modelos?" "free-zen,multi-provider,anthropic,openai,custom")"

model_note=""
case "$MODEL_TIER" in
  free-zen)
    def_planner="opencode/kimi-k2.5-free"; def_executor="opencode/glm-4.7-flash"; def_reviewer="opencode/glm-4.7-flash"
    model_note="Zen free: confirme os IDs com 'opencode models' no TUI. Modelos free podem usar seus dados para treino — não use com código sensível."
    ;;
  multi-provider)
    def_planner="github-models/openai/o3"; def_executor="nvidia/qwen/qwen3-coder-480b-a35b-instruct"; def_reviewer="groq/llama-3.1-8b-instant"
    model_note="Multi-provider free: exige conta/credencial gratuita de cada provider."
    ;;
  anthropic)
    def_planner="anthropic/claude-opus-4-5"; def_executor="anthropic/claude-sonnet-4-6"; def_reviewer="anthropic/claude-haiku-4-5"
    ;;
  openai)
    def_planner="openai/gpt-5.2"; def_executor="openai/gpt-5.2-mini"; def_reviewer="openai/gpt-5.2-mini"
    ;;
  *)
    def_planner=""; def_executor=""; def_reviewer=""
    ;;
esac

MODEL_PLANNER="$(ask MODEL_PLANNER  "Modelo do ARCHITECT (o mais forte)" "$def_planner")"
MODEL_EXECUTOR="$(ask MODEL_EXECUTOR "Modelo do ENGINEER (executor)" "$def_executor")"
MODEL_REVIEWER="$(ask MODEL_REVIEWER "Modelo do REVIEWER/SUPORTE (mais leve)" "$def_reviewer")"
[[ -n "$model_note" ]] && warn "$model_note"

# ═════════════════════════════════════════════════════════
# 5. AGENTES
# ═════════════════════════════════════════════════════════
echo ""; echo "${YELLOW}--- Agentes (papéis) ---${NC}"
agents_sel=()
multiselect AGENTS "Quais agentes instalar?" "architect,devops-engineer,developer,reviewer,suporte" agents_sel
if (( ${#agents_sel[@]} == 0 )); then
  agents_sel=(architect devops-engineer reviewer)
  info "Nenhum selecionado — instalando trio padrão: architect, devops-engineer, reviewer"
fi

default_agent=""
for a in "${agents_sel[@]}"; do
  case "$a" in
    architect|devops-engineer|developer|suporte) default_agent="$a"; break ;;
  esac
done
if [[ -z "$default_agent" ]]; then
  agents_sel+=(devops-engineer); default_agent="devops-engineer"
  warn "Só subagents selecionados — adicionando devops-engineer como primary/default"
fi

# ═════════════════════════════════════════════════════════
# 6. INSTALAR AGENTES
# ═════════════════════════════════════════════════════════
echo ""
info "Instalando agentes em $AGENTS_DIR ..."
install_agent() {
  local name="$1" model="$2"
  local src="$TPL_DIR/agents/${name}.md.tpl"
  local dst="$AGENTS_DIR/${name}.md"
  [[ -f "$src" ]] || { warn "Template não encontrado: $src — pulando"; return; }
  backup_if_exists "$dst"
  sed -e "s|{{MODEL}}|${model}|g" "$src" > "$dst"
  ok "agent: $name (modelo: $model)"
}
for a in "${agents_sel[@]}"; do
  case "$a" in
    architect)       install_agent architect "$MODEL_PLANNER" ;;
    developer)       install_agent developer "$MODEL_EXECUTOR" ;;
    devops-engineer) install_agent devops-engineer "$MODEL_EXECUTOR" ;;
    reviewer)        install_agent reviewer "$MODEL_REVIEWER" ;;
    suporte)         install_agent suporte "$MODEL_REVIEWER" ;;
  esac
done

# ═════════════════════════════════════════════════════════
# 7. INSTALAR COMMANDS
# ═════════════════════════════════════════════════════════
echo ""
info "Instalando commands em $COMMANDS_DIR ..."
for cmd_file in "$TPL_DIR/commands/"*.md; do
  [[ -e "$cmd_file" ]] || continue
  base="$(basename "$cmd_file")"
  backup_if_exists "$COMMANDS_DIR/$base"
  cp "$cmd_file" "$COMMANDS_DIR/$base"
  ok "command: /${base%.md}"
done

# ═════════════════════════════════════════════════════════
# 8. INSTALAR PLUGINS (a camada OS)
# ═════════════════════════════════════════════════════════
echo ""
info "Instalando plugins em $PLUGINS_DIR ..."
for plugin_file in "$TPL_DIR/plugins/"*.ts; do
  [[ -e "$plugin_file" ]] || continue
  pbase="$(basename "$plugin_file")"
  backup_if_exists "$PLUGINS_DIR/$pbase"
  cp "$plugin_file" "$PLUGINS_DIR/$pbase"
  ok "plugin: ${pbase%.ts}"
done

# ═════════════════════════════════════════════════════════
# 9. MEMÓRIA (ledger + handoff placeholders)
# ═════════════════════════════════════════════════════════
if [[ ! -f "$OS_DIR/ledger.md" ]]; then
  cat > "$OS_DIR/ledger.md" <<'LED'
# Ledger de aprendizado

> Alimentado automaticamente por gateguard ([blocked]) e session-learn ([failure]).
> Use o command /learn para revisar e promover recorrências ao AGENTS.md.

LED
  ok "memória: $OS_DIR/ledger.md"
fi

# ═════════════════════════════════════════════════════════
# 10. DOCS
# ═════════════════════════════════════════════════════════
echo ""
info "Instalando docs ..."
cp "$TPL_DIR/docs/OS.md" "$DOCS_DIR/OS.md"; ok "docs/OS.md"
if [[ -n "$ADR_DIR" ]]; then
  for f in README.md TEMPLATE.md; do
    if [[ ! -f "$ADR_DIR/$f" ]]; then
      cp "$TPL_DIR/docs/adr/$f" "$ADR_DIR/$f"; ok "docs/adr/$f"
    fi
  done
fi

# ═════════════════════════════════════════════════════════
# 11. GERAR opencode.json (via jq — JSON válido garantido)
# ═════════════════════════════════════════════════════════
echo ""
info "Gerando $CONFIG_FILE ..."
cfg='{"$schema":"https://opencode.ai/config.json"}'
cfg="$(jq --arg d "$default_agent" '. + {default_agent: $d, mcp: {}}' <<< "$cfg")"

mcps_installed=()
if has AWS "${clouds[@]:-}"; then
  cfg="$(jq --arg r "$AWS_REGION" '.mcp.aws = {
    type: "local",
    command: ["uvx", "awslabs.aws-api-mcp-server@latest"],
    environment: { AWS_REGION: $r },
    enabled: true
  }' <<< "$cfg")"
  mcps_installed+=("aws")
fi
if [[ "$CICD" == "Azure Pipelines" && -n "$AZDO_ORG" ]]; then
  cfg="$(jq --arg o "$AZDO_ORG" '.mcp["azure-devops"] = {
    type: "local",
    command: ["npx", "-y", "@azure-devops/mcp", $o, "-d", "pipelines", "repositories", "work-items"],
    enabled: true
  }' <<< "$cfg")"
  mcps_installed+=("azure-devops")
fi
if [[ "$IAC" == "Terraform" ]]; then
  tf_enabled=true
  command -v docker >/dev/null 2>&1 || { tf_enabled=false; warn "Docker ausente — MCP terraform instalado desabilitado"; }
  cfg="$(jq --argjson e "$tf_enabled" '.mcp.terraform = {
    type: "local",
    command: ["docker", "run", "-i", "--rm", "hashicorp/terraform-mcp-server"],
    enabled: $e
  }' <<< "$cfg")"
  mcps_installed+=("terraform")
fi
if [[ "$USE_K8S" == "Sim" ]]; then
  cfg="$(jq '.mcp.kubernetes = {
    type: "local",
    command: ["npx", "-y", "kubernetes-mcp-server@latest"],
    enabled: false
  }' <<< "$cfg")"
  mcps_installed+=("kubernetes (disabled)")
fi

backup_if_exists "$CONFIG_FILE"
jq . <<< "$cfg" > "$CONFIG_FILE"
jq empty "$CONFIG_FILE" || { err "JSON inválido gerado — abortando"; exit 1; }
ok "Config válida: $CONFIG_FILE"

# ═════════════════════════════════════════════════════════
# 12. GERAR AGENTS.md
# ═════════════════════════════════════════════════════════
echo ""
info "Gerando $AGENTS_MD ..."
backup_if_exists "$AGENTS_MD"

cat <<'HDR' > "$AGENTS_MD"
# Convenções do projeto

> Gerado pelo setup-opencode-os. Carregado em toda sessão.
> A camada OS (plugins) impõe o que este arquivo apenas descreve.

HDR

# shellcheck disable=SC2129  # sequência de >> intencional, um bloco por seção
{
  echo "## Agentes (papéis — alterne com Tab, invoque subagent com @)"
  echo ""
  for a in "${agents_sel[@]}"; do
    case "$a" in
      architect)       printf -- '- `@architect` — planeja e gera ADRs em docs/adr/ (nunca implementa)\n' ;;
      devops-engineer) printf -- '- `@devops-engineer` — implementa ADRs aprovados (infra/IaC/GitOps)\n' ;;
      developer)       printf -- '- `@developer` — escreve código/automação (scripts, tools, operators, lambdas); infra é do devops-engineer\n' ;;
      reviewer)        printf -- '- `@reviewer` — valida implementação contra o ADR (read-only, subagent)\n' ;;
      suporte)         printf -- '- `@suporte` — diagnóstico read-only de incidentes\n' ;;
    esac
  done
  echo ""
  echo "## Commands"
  echo ""
  echo "- \`/recall\` — retoma o contexto da última sessão (handoff de memória)"
  echo "- \`/learn\` — revisa o ledger e promove pegadinhas recorrentes para este arquivo"
  echo "- \`/new-adr\` — cria um novo ADR sequencial a partir do template"
  echo ""
  if (( ${#mcps_installed[@]} > 0 )); then
    echo "## MCPs configurados"
    echo ""
    for m in "${mcps_installed[@]}"; do printf -- '- %s\n' "$m"; done
    echo ""
  fi
  echo "## Modelos"
  echo ""
  printf -- '- architect: `%s`\n' "$MODEL_PLANNER"
  printf -- '- devops-engineer: `%s`\n' "$MODEL_EXECUTOR"
  printf -- '- reviewer/suporte: `%s`\n' "$MODEL_REVIEWER"
  echo ""
} >> "$AGENTS_MD"

cat <<OSBLOCK >> "$AGENTS_MD"
## ⚡ Camada OS (plugins que IMPÕEM as regras)

Ver \`docs/OS.md\` para detalhes. Três plugins auto-descobertos em \`.opencode/plugins/\`:

- **gateguard** — BLOQUEIA comandos destrutivos e mutação direta de prod.
- **session-memory** — grava handoff em \`.opencode/os/memory/last-session.md\` e
  sobrevive à compactação de contexto.
- **session-learn** — registra falhas no ledger \`.opencode/os/memory/ledger.md\`.

Profile ativo (env \`OS_HOOK_PROFILE\`): **${OS_HOOK_PROFILE}**
(minimal | standard | strict). Escapes do gateguard: \`OS_GATEGUARD=off\`,
\`OS_GATEGUARD_ALLOW="regex1,regex2"\`.

### No início da sessão
Rode \`/recall\` para retomar o handoff. Consulte "Pegadinhas conhecidas" abaixo.

OSBLOCK

cat <<'FTR' >> "$AGENTS_MD"
## Regras invioláveis (impostas pelo gateguard)

- **GitOps**: mudança em K8s vai via COMMIT nos repos de manifests;
  PROIBIDO `kubectl apply/patch/delete` direto. Use `kubectl get/describe/diff`.
- **Terraform**: `terraform plan -out=tfplan` → revisar → `terraform apply tfplan`.
  Nunca `apply` cru nem `-auto-approve`. `destroy` só via ADR aprovado.
- **Destrutivos bloqueados**: `rm -rf` em raiz, `git push --force`,
  `git reset --hard`, `chmod 777`, `DROP`/`TRUNCATE`.
- **Secrets**: apenas Key Vault / Variable Groups — nunca hardcode, nunca em logs.
- **Pin de versões**: `~> X.Y` em providers; SHA/versão exata em imagens (nunca `:latest`).
- **Fluxo**: architect gera ADR → humano aprova → engineer implementa → @reviewer valida → PR.

## Política de tool use (importante para modelos free)

- NUNCA afirme o estado do ambiente sem verificar com tool antes
- NUNCA invente flags de CLI: confirme com `--help` ou MCP
- Em dúvida, PARE e pergunte — não preencha lacunas com suposição

## Pegadinhas conhecidas

> Alimentada pelo command `/learn` a partir do ledger. Comece vazia; cresce com o uso.

<!-- adicione aqui as pegadinhas promovidas do ledger -->
FTR

ok "AGENTS.md gerado"

# ═════════════════════════════════════════════════════════
# 13. RESUMO
# ═════════════════════════════════════════════════════════
echo ""
echo "${GREEN}╔══════════════════════════════════════╗${NC}"
echo "${GREEN}║           Setup concluído!            ║${NC}"
echo "${GREEN}╚══════════════════════════════════════╝${NC}"
echo ""
info "Camada OS instalada com profile: ${YELLOW}${OS_HOOK_PROFILE}${NC}"
info "Plugins: gateguard, session-memory, session-learn"
info "Próximo passo: abra 'opencode' e rode /recall"
echo ""
