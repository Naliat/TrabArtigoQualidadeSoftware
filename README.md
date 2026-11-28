# Eficiência Energética na Programação Funcional: Elixir vs. Haskell em Aplicações Web

Este repositório contém o código-fonte das aplicações web com renderização no servidor (SSR puro), os módulos nativos de coleta de métricas, os resultados experimentais e o artigo científico em LaTeX desenvolvidos para a disciplina de Qualidade de Software.

## Estrutura do Projeto

```text
TrabArtigoQualidadeSoftware/
├── codicoFOnte/
│   ├── api_elixir/          # Aplicação web SSR e benchmark nativo em Elixir (Bandit + Plug)
│   ├── api-haskell/         # Aplicação web SSR e benchmark nativo em Haskell (GHC + Network.Socket)
│   └── monitor/             # Resultados brutos (.txt) e script Python exclusivo para gráficos
├── dataset/
│   └── archive/             # Local do CSV original do PaySim (não versionado pelo tamanho)
└── relatorio/
    ├── artigo.tex           # Fonte LaTeX do artigo (modelo CBSoft/SBES acmart)
    ├── artigo.pdf           # Artigo compilado
    └── refs.bib             # Base bibliográfica com DOIs
```

## Dataset Utilizado (PaySim)

O estudo utiliza integralmente o conjunto de dados público PaySim (6.362.620 transações financeiras simuladas, ~493 MB):
- Download oficial (Kaggle): https://www.kaggle.com/datasets/ealaxi/paysim1
- Após baixar e extrair o arquivo `PS_20174392719_1491204439457_log.csv`, coloque-o em:
  ```text
  dataset/archive/PS_20174392719_1491204439457_log.csv
  ```

## Como Funciona o Código

Ambas as aplicações expõem as mesmas 6 funcionalidades web SSR (HTML gerado 100% no servidor, sem JavaScript no cliente) e processam o CSV completo em fluxo contínuo (*streaming*) com uso constante de memória:

| Rota HTTP | Funcionalidade |
| :--- | :--- |
| `/` | Estatísticas gerais, variação média de saldo e contagem de fraudes |
| `/ui/transactions?offset=0&limit=20` | Consulta paginada de transações |
| `/ui/filter?start_step=1&end_step=168` | Filtragem por intervalo de horas simuladas (`step`) |
| `/ui/by-category` | Agrupamento de volume, média e fraudes por tipo (`type`) |
| `/ui/top?n=10` | Seleção das *N* maiores transações por valor |
| `/ui/report` | Relatório financeiro consolidado (resumo, tipos, totais diários e top 5) |

- Elixir (`codicoFOnte/api_elixir/`): utiliza `Plug` sobre `Bandit` (`lib/router.ex`), leitura em fluxo com `File.stream!([:read_ahead])` e `Enum.reduce` (`lib/transaction_store.ex`), renderização HTML em `lib/html_view.ex` e auto-medição em `lib/benchmark.ex`.
- Haskell (`codicoFOnte/api-haskell/Main.hs`): servidor TCP concorrente com `Network.Socket` e `forkIO`, leitura em blocos sob demanda com `Data.ByteString.Lazy.Char8`, dobras estritas (`foldl'`), conversão numérica direta sobre `ByteString` (`parseDouble`) e auto-medição via `--benchmark` usando `System.CPUTime.getCPUTime`.
- Métricas coletadas nativamente: tempo decorrido, vazão (req/s), CPU multi-core (`/proc/self/stat` no Elixir; `getCPUTime` no Haskell), pico de memória residente (`VmRSS` em `/proc/self/status`) e energia em Joules (via Intel RAPL em `/sys/class/powercap/intel-rapl:0/energy_uj` ou modelo linear TDP quando sem privilégios de superusuário).

## Pré-requisitos

- Elixir >= 1.14 / Erlang/OTP >= 25
- GHC >= 9.4 (com pacotes padrão `bytestring`, `containers`, `network`, `time`)
- Python 3 com `matplotlib` e `numpy` (usado exclusivamente para plotar os gráficos a partir dos `.txt`)
- LaTeX (`texlive` + `latexmk`) para compilar o artigo

## Como Compilar e Rodar as Aplicações Web

### 1. Aplicação em Elixir (porta `4101`)
```bash
cd codicoFOnte/api_elixir
MIX_ENV=prod mix compile
PORT=4101 MIX_ENV=prod mix run --no-halt
```
Acesse no navegador: `http://127.0.0.1:4101/`

### 2. Aplicação em Haskell (porta `4100`)
```bash
cd codicoFOnte/api-haskell
ghc -O2 -threaded -rtsopts Main.hs -o servidor
PORT=4100 ./servidor +RTS -N
```
Acesse no navegador: `http://127.0.0.1:4100/`

## Como Executar os Benchmarks e Gerar os Gráficos

Os benchmarks executam 3 repetições nas escalas `100k`, `1M`, `3M` e `6,36M` (100% do PaySim), além do perfil individual das 6 operações em `6,36M`, gravando tudo em `codicoFOnte/monitor/results.txt` e `results_ops.txt`:

```bash
# 1. Benchmark nativo em Elixir
cd codicoFOnte/api_elixir
MIX_ENV=prod mix run --no-start -e "ApiElixir.Benchmark.run()"

# 2. Benchmark nativo em Haskell
cd ../api-haskell
./servidor --benchmark +RTS -N

# 3. Gerar gráficos PDF a partir dos arquivos .txt
python3 ../monitor/plot_charts.py
```

