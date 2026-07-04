# setup-opencode-os

> **Especialização**: a **camada "sistema operacional"** do agente — enforcement,
> memória e aprendizado contínuo por cima dos agentes de DevOps.

Setup de [OpenCode](https://opencode.ai) inspirado no
[ECC](https://github.com/affaan-m/ECC) (gateguard, memory persistence,
continuous learning), mas **reimplementado nativo no OpenCode** e enxuto para
o contexto DevOps/GitOps. Um comando instala 3 plugins, agentes, commands e
config validada.

## A ideia em uma frase

Em vez de *confiar* que o modelo vai lembrar das regras do `AGENTS.md`, três
plugins tornam o comportamento **imposto por máquina**:

| Plugin | Faz | Resolve |
|---|---|---|
| **gateguard** | bloqueia comando destrutivo / mutação direta de prod | modelo esquece regra inviolável |
| **session-memory** | handoff entre sessões + sobrevive à compactação | agente "amnésico" e perdido em sessão longa |
| **session-learn** | registra falhas/near-misses no ledger | erros repetidos que nunca viram conhecimento |

```
┌──────────────┬──────────────────┬─────────────────────────────┐
│  gateguard   │  session-memory  │  session-learn              │
│  (enforce)   │  (lembra)        │  (aprende)                  │
└──────┬───────┴────────┬─────────┴──────────────┬──────────────┘
       │                │                        │
       ▼                ▼                        ▼
   BLOQUEIA        .opencode/os/memory/     ledger.md → /learn
   bash perigoso   last-session.md          → "Pegadinhas conhecidas"
```

Detalhes completos em [`templates/docs/OS.md`](templates/docs/OS.md).

## Qual setup usar?

| Aspecto | **setup-opencode-os** | setup-opencode | setup-opencode-harness |
|---|---|---|---|
| **Foco** | **camada de sistema: enforce + memória + learning** | DevOps operando infra | loop agêntico com checks/spec |
| **Núcleo** | **3 plugins (gateguard/memory/learn)** | skills + agentes + ADR | registry de checks (gate/audit) |
| **Quando usar** | **quer trilhos automáticos e memória persistente** | quer skills de infra prontas | quer spec-driven + quality gates |

Os três são complementares — a camada OS pode conviver com os outros.

## Comece por aqui

### 0. Pré-requisitos

```bash
curl -fsSL https://opencode.ai/install | bash   # o motor
jq --version     # apt install jq / brew install jq
bash --version   # 4.3+ (macOS: brew install bash)
node --version   # 20+ (para MCPs npm-based)
```

### 1. Instalar

```bash
cd setup-opencode-os
./setup.sh                          # wizard interativo
# ou, padronizando o time:
./setup.sh --answers answers.env    # cópia de answers.env.example
```

O wizard pergunta stack, modelos, agentes e o **hook profile** (minimal /
standard / strict). Gera `opencode.json`, `AGENTS.md` (com as regras
invioláveis e a seção "Pegadinhas conhecidas"), agentes, commands e os plugins.

### 2. Usar

```bash
opencode
```

- `/recall` — retoma o contexto da última sessão
- Trabalhe normalmente. O **gateguard** bloqueia `kubectl apply`,
  `terraform apply` sem plan, `rm -rf`, etc. — o agente é forçado ao fluxo GitOps.
- `/learn` — periodicamente, promove as pegadinhas recorrentes do ledger para o `AGENTS.md`.

## Hook profiles

Controle a intensidade sem editar arquivo, via env:

```bash
export OS_HOOK_PROFILE=minimal    # dev local permissivo (só destrutivos)
export OS_HOOK_PROFILE=standard   # default: destrutivos + anti-GitOps
export OS_HOOK_PROFILE=strict     # + push p/ main, helm, tag :latest
```

Escapes do gateguard (use com consciência):

```bash
export OS_GATEGUARD=off                       # desliga o plugin
export OS_GATEGUARD_ALLOW="kubectl apply -f qa"  # exceções (regex, vírgula)
```

## Estrutura

```
setup-opencode-os/
├── setup.sh                     # instalador (idempotente, com backup)
├── answers.env.example          # modo não-interativo
├── azure-pipelines.yml          # CI: bash -n + shellcheck + bats
├── templates/
│   ├── agents/                  # architect, devops-engineer, reviewer, suporte
│   ├── commands/                # learn, recall, new-adr
│   ├── plugins/                 # gateguard, session-memory, session-learn  ← a camada OS
│   └── docs/                    # OS.md + adr/
└── tests/
    ├── setup.bats               # testes do instalador
    └── fixtures/answers.env
```

## Rodar os testes

```bash
bash -n setup.sh          # sintaxe
shellcheck setup.sh       # lint
bats tests/               # testes de ponta a ponta
```

## Créditos

Conceitos inspirados no [ECC](https://github.com/affaan-m/ECC) (MIT).
Reimplementados do zero para a API de plugin do OpenCode — nenhum código do
ECC foi copiado.

## Licença

MIT — veja [LICENSE](LICENSE).
