#!/usr/bin/env bats
# Testes do setup-opencode-os — rode com: bats tests/

REPO_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"

setup() {
  TMP="$(mktemp -d)"
  cd "$TMP"
}

teardown() {
  rm -rf "$TMP"
}

run_setup() {
  run bash "$REPO_DIR/setup.sh" --answers "$REPO_DIR/tests/fixtures/answers.env"
}

@test "setup roda sem erro em modo não-interativo" {
  run_setup
  [ "$status" -eq 0 ]
}

@test "gera opencode.json válido (jq empty)" {
  run_setup
  [ -f opencode.json ]
  run jq empty opencode.json
  [ "$status" -eq 0 ]
}

@test "default_agent é um primary" {
  run_setup
  da="$(jq -r .default_agent opencode.json)"
  [ "$da" = "architect" ]
}

@test "MCPs condicionais: aws e azure-devops presentes, org correta" {
  run_setup
  [ "$(jq -r '.mcp.aws.enabled' opencode.json)" = "true" ]
  run jq -e '.mcp["azure-devops"].command | index("testorg")' opencode.json
  [ "$status" -eq 0 ]
}

@test "os 3 plugins da camada OS são instalados" {
  run_setup
  [ -f .opencode/plugins/gateguard.ts ]
  [ -f .opencode/plugins/session-memory.ts ]
  [ -f .opencode/plugins/session-learn.ts ]
}

@test "agents instalados com modelo substituído (sem placeholder)" {
  run_setup
  [ -f .opencode/agents/architect.md ]
  [ -f .opencode/agents/devops-engineer.md ]
  [ -f .opencode/agents/developer.md ]
  [ -f .opencode/agents/reviewer.md ]
  [ -f .opencode/agents/suporte.md ]
  grep -q "model: opencode/kimi-k2.5-free" .opencode/agents/architect.md
  ! grep -q "{{MODEL}}" .opencode/agents/architect.md
}

@test "commands instalados" {
  run_setup
  [ -f .opencode/commands/learn.md ]
  [ -f .opencode/commands/recall.md ]
  [ -f .opencode/commands/new-adr.md ]
}

@test "ledger e diretório de memória criados" {
  run_setup
  [ -f .opencode/os/memory/ledger.md ]
}

@test "docs OS.md e docs/adr gerados" {
  run_setup
  [ -f docs/OS.md ]
  [ -f docs/adr/TEMPLATE.md ]
  [ -f docs/adr/README.md ]
}

@test "AGENTS.md reflete o profile escolhido e as regras invioláveis" {
  run_setup
  [ -f AGENTS.md ]
  grep -q "profile ativo" AGENTS.md || grep -qi "Profile ativo" AGENTS.md
  grep -q "strict" AGENTS.md
  grep -q "gateguard" AGENTS.md
  grep -q "Pegadinhas conhecidas" AGENTS.md
}
