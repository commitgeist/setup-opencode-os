# A camada OS (Operating System) do agente

`setup-opencode-os` adiciona uma **camada de sistema** por cima dos agentes de
DevOps: em vez de confiar que o modelo vai lembrar das regras, três plugins
tornam o comportamento **imposto por máquina**, com memória e aprendizado.

Inspirado no [ECC](https://github.com/affaan-m/ECC) (gateguard, memory
persistence, continuous learning), mas **reimplementado nativo no OpenCode** e
reduzido ao essencial para o contexto DevOps/GitOps deste repositório.

```
┌──────────────────────────────────────────────────────────────────┐
│                     CAMADA OS DO AGENTE                            │
├──────────────┬──────────────────┬─────────────────────────────────┤
│  gateguard   │  session-memory  │  session-learn                  │
│  (enforce)   │  (lembra)        │  (aprende)                      │
├──────────────┼──────────────────┼─────────────────────────────────┤
│ bloqueia     │ handoff entre    │ registra falhas/near-misses     │
│ comando      │ sessões +        │ no ledger; /learn promove       │
│ destrutivo/  │ sobrevive à      │ recorrências para as            │
│ anti-GitOps  │ compactação      │ "Pegadinhas conhecidas"         │
└──────────────┴──────────────────┴─────────────────────────────────┘
                          │
                          ▼
        .opencode/os/memory/
        ├── last-session.md   ← handoff (session-memory)
        └── ledger.md         ← near-misses + falhas (gateguard + session-learn)
```

## Por que isso importa

| Camada | Força | Problema |
|---|---|---|
| AGENTS.md | instrução em linguagem natural | modelo esquece |
| Skill | workflow passo a passo | modelo pula passo |
| **Plugin (OS)** | **código que bloqueia/persiste** | **não depende da atenção do modelo** |

Modelos free são os que mais esquecem regra e se perdem em sessão longa. A
camada OS existe justamente para segurar esses casos.

## 1. gateguard — enforcement

Intercepta a tool `bash` e **bloqueia** duas classes de comando das regras
invioláveis do AGENTS.md:

- **Destrutivos**: `rm -rf` em raízes perigosas, `git push --force`,
  `git reset --hard`, `git clean -f`, `chmod 777`, `DROP`/`TRUNCATE`,
  `terraform destroy`, `dd`/`mkfs`.
- **Anti-GitOps**: `kubectl apply/patch/delete/...` (mudança em K8s vai via
  commit nos `argocd-manifests-*`), `terraform apply` sem plan file.

Quando bloqueia, registra o near-miss no ledger. Escapes: `OS_GATEGUARD=off`
e `OS_GATEGUARD_ALLOW="regex1,regex2"`.

## 2. session-memory — persistência

- Acumula arquivos editados + comandos durante a sessão.
- Ao ficar idle, grava `.opencode/os/memory/last-session.md` (handoff).
- No hook de compactação, re-injeta o handoff — o agente **não esquece** onde
  estava em sessões longas.

Use o command `/recall` para retomar o contexto no início de uma sessão.

## 3. session-learn — aprendizado contínuo

- Captura comandos que **falharam** (`command not found`, `Error:`, exit != 0)
  e grava como candidatos a pegadinha no ledger.
- O command `/learn` lê o ledger, agrupa recorrências e ajuda a **promover**
  as importantes para a seção "Pegadinhas conhecidas" do AGENTS.md.

Sem LLM: é evidência determinística e barata, não extração por IA.

## Hook profiles

Controle a intensidade da camada OS por env (sem editar arquivo):

| `OS_HOOK_PROFILE` | gateguard | memory | learn |
|---|---|---|---|
| `minimal` | só destrutivos | off | off |
| `standard` (default) | destrutivos + anti-GitOps | on | on |
| `strict` | + push p/ main, helm, `:latest` | on | on |

```bash
# dev local mais permissivo
export OS_HOOK_PROFILE=minimal

# CI / produção
export OS_HOOK_PROFILE=strict
```

## Onde ficam os plugins

```
.opencode/plugins/            ← local (por-repo)
~/.config/opencode/plugins/   ← global (todo projeto)
```

O OpenCode auto-descobre todo `.ts` nesses diretórios.
