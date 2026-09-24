// eng-uat-triage canvas
import {
  BarChart,
  Card,
  CardBody,
  CardHeader,
  CollapsibleSection,
  Grid,
  H1,
  H2,
  H3,
  Link,
  Pill,
  Row,
  Select,
  Stack,
  Stat,
  Table,
  Text,
  UsageBar,
  useCanvasState,
  useHostTheme,
  useMemo,
} from "cursor/canvas";
import type { TableProps, TableRowTone, UsageBarSegment } from "cursor/canvas";

type GateRow = {
  key: string | null;
  url: string | null;
  role: string;
  status: string | null;
  owner: string;
  unassigned: boolean;
  stalled: boolean;
  lastActivity: string | null;
  description: string;
  unblocks: string[];
};

type ChainRow = {
  key: string;
  role: string;
  status: string;
  note: string;
};

type EscalationRow = {
  key: string;
  url: string | null;
  summary: string;
  subState: string;
  rung: string;
  confidence: string;
  currentStatus: string;
  recommendedStatus: string;
  keepsStatus: boolean;
  owner: string;
  team: string;
  nextGate: string;
  changesWhen: string;
  needsDecision: string[];
  flags: string[];
  excluded: string[];
  chain: ChainRow[];
  nestedUnder: string | null;
};

type UmbrellaRow = {
  key: string;
  url: string | null;
  summary: string;
  issueType: string;
  owner: string;
  total: number;
  closed: number;
  open: number;
  declined: string[];
  openChildren: string[];
  linkedDev: string[];
};

type BacklogRow = {
  key: string;
  url: string | null;
  team: string;
  status: string;
  priority: string;
  assignee: string;
  blocked: boolean;
  escalations: string[];
};

type DecisionRow = {
  key: string;
  url: string | null;
  subState: string;
  items: string[];
};

type TriageData = {
  runId: string;
  asOf: string;
  scopeNote: string;
  totals: {
    tier1: number;
    tier2: number;
    tier3: number;
    tier4: number;
    umbrellas: number;
    needsDecision: number;
    reported: number;
    openEscalations: number;
  };
  subStates: { label: string; count: number }[];
  gates: GateRow[];
  decisions: DecisionRow[];
  escalations: EscalationRow[];
  umbrellas: UmbrellaRow[];
  backlog: BacklogRow[];
  dataQuality: string[];
  filters: { label: string; url: string }[];
};

type SortDirection = "asc" | "desc";

type SortState = { column: string; direction: SortDirection } | null;

type SortValue = string | number | null;

type Cell = TableProps["rows"][number][number];

type Column<Row> = {
  id: string;
  header: string;
  cell: (row: Row) => Cell;
  sortValue?: (row: Row) => SortValue | SortValue[];
  firstDirection?: SortDirection;
};

const DATA: TriageData = /*DATA_JSON*/;

const SUB_STATE_LABELS: Record<string, string> = {
  "1A": "Ready to close",
  "1B": "Close after confirmation",
  "2A": "Waiting on QA regression",
  "2B": "QA not requested",
  "2C": "Ready for deployment",
  "3": "Dev in flight",
  "4": "Dev not started",
};

const PRIORITY_WEIGHT: Record<string, number> = {
  blocker: 5,
  highest: 5,
  critical: 4,
  high: 4,
  major: 3,
  medium: 3,
  minor: 2,
  low: 2,
  trivial: 1,
  lowest: 1,
};

const CONFIDENCE_WEIGHT: Record<string, number> = { high: 3, medium: 2, low: 1 };

const DIRECTION_LABEL: Record<SortDirection, string> = { asc: "ascending", desc: "descending" };

const TEXT_ORDER = new Intl.Collator("en", { numeric: true, sensitivity: "base" });

function IssueLink({ issueKey, url }: { issueKey: string; url: string | null }) {
  if (url) {
    return <Link href={url}>{issueKey}</Link>;
  }
  return (
    <Text as="span" weight="semibold">
      {issueKey}
    </Text>
  );
}

function isBlank(value: SortValue): boolean {
  return value === null || value === "";
}

function compareKeys(left: SortValue[], right: SortValue[], sign: number): number {
  for (let index = 0; index < left.length; index += 1) {
    const a = left[index];
    const b = right[index];
    const aBlank = isBlank(a);
    if (aBlank !== isBlank(b)) {
      // Blanks sort last either way.
      return aBlank ? 1 : -1;
    }
    if (!aBlank) {
      const order = typeof a === "number" && typeof b === "number" ? a - b : TEXT_ORDER.compare(String(a), String(b));
      if (order !== 0) {
        return order * sign;
      }
    }
  }
  return 0;
}

function sortKey<Row>(column: Column<Row>, row: Row): SortValue[] {
  const value = column.sortValue ? column.sortValue(row) : null;
  return Array.isArray(value) ? value : [value];
}

function sortRows<Row>(rows: Row[], column: Column<Row>, direction: SortDirection): Row[] {
  const sign = direction === "desc" ? -1 : 1;
  return rows
    .map((row, index) => ({ row, index, key: sortKey(column, row) }))
    .sort((a, b) => compareKeys(a.key, b.key, sign) || a.index - b.index)
    .map((entry) => entry.row);
}

function nextSort<Row>(current: SortState, column: Column<Row>): SortState {
  const first = column.firstDirection ?? "asc";
  if (current === null || current.column !== column.id) {
    return { column: column.id, direction: first };
  }
  if (current.direction === first) {
    return { column: column.id, direction: first === "asc" ? "desc" : "asc" };
  }
  return null;
}

function SortHeader({
  label,
  direction,
  next,
  onSort,
}: {
  label: string;
  direction: SortDirection | null;
  next: SortState;
  onSort: (next: SortState) => void;
}) {
  const theme = useHostTheme();
  const state = direction ? `sorted ${DIRECTION_LABEL[direction]}` : "not sorted";
  const action = next ? `sort ${DIRECTION_LABEL[next.direction]}` : "restore the default order";
  return (
    <button
      type="button"
      title={`${label}: ${state}. Click to ${action}.`}
      onClick={() => onSort(next)}
      style={{
        display: "inline-flex",
        alignItems: "center",
        gap: 6,
        margin: 0,
        padding: 0,
        border: "none",
        background: "transparent",
        color: "inherit",
        font: "inherit",
        textAlign: "inherit",
        whiteSpace: "nowrap",
        cursor: "pointer",
      }}
    >
      {label}
      <svg width={8} height={12} viewBox="0 0 8 12" aria-hidden="true">
        <path d="M4 1L7.5 5H0.5Z" fill={direction === "asc" ? "currentColor" : theme.text.quaternary} />
        <path d="M4 11L0.5 7H7.5Z" fill={direction === "desc" ? "currentColor" : theme.text.quaternary} />
      </svg>
    </button>
  );
}

function useSortableTable<Row>(stateKey: string, rows: Row[], columns: Column<Row>[]) {
  const [saved, setSaved] = useCanvasState<SortState>(stateKey, null);
  const active = columns.find((column) => column.sortValue && column.id === saved?.column);
  const sort: SortState = active ? { column: active.id, direction: saved?.direction === "desc" ? "desc" : "asc" } : null;
  const sorted = active && sort ? sortRows(rows, active, sort.direction) : rows;
  return {
    rows: sorted,
    cells: sorted.map((row) => columns.map((column) => column.cell(row))),
    headers: columns.map((column) =>
      column.sortValue ? (
        <SortHeader
          label={column.header}
          direction={sort !== null && sort.column === column.id ? sort.direction : null}
          next={nextSort(sort, column)}
          onSort={setSaved}
        />
      ) : (
        column.header
      ),
    ),
  };
}

function Header() {
  const theme = useHostTheme();
  return (
    <Stack gap={4}>
      <H1>ENG/UAT escalation triage</H1>
      <Text style={{ color: theme.text.secondary }}>
        As of {DATA.asOf} - {DATA.scopeNote}. {DATA.totals.openEscalations} open escalations,{" "}
        {DATA.totals.reported} classified on the verification ladder.
      </Text>
    </Stack>
  );
}

function Summary() {
  const totals = DATA.totals;
  const ladderTotal = totals.tier1 + totals.tier2 + totals.tier3 + totals.tier4;
  const segments: UsageBarSegment[] = [
    { id: "tier-1", value: totals.tier1, color: "green" },
    { id: "tier-2", value: totals.tier2, color: "blue" },
    { id: "tier-3", value: totals.tier3, color: "yellow" },
    { id: "tier-4", value: totals.tier4, color: "orange" },
  ];
  return (
    <Stack gap={12}>
      <Row gap={32} wrap>
        <Stat value={totals.tier1} label="Ready to close" tone="success" />
        <Stat value={totals.tier2} label="Waiting on QA or deployment" tone="info" />
        <Stat value={totals.tier3} label="Dev in flight" />
        <Stat value={totals.tier4} label="Dev not started" tone="warning" />
        <Stat value={totals.umbrellas} label="Umbrella trackers" />
        <Stat
          value={totals.needsDecision}
          label="Needs a decision"
          tone={totals.needsDecision > 0 ? "danger" : undefined}
        />
      </Row>
      {ladderTotal > 0 ? (
        <UsageBar
          total={ladderTotal}
          segments={segments}
          topLeftLabel="Tier 1 / Tier 2 / Tier 3 / Tier 4 share of classified escalations"
          topRightLabel={`${ladderTotal} escalations`}
        />
      ) : null}
    </Stack>
  );
}

const GATE_COLUMNS: Column<GateRow>[] = [
  {
    id: "gate",
    header: "Gate",
    cell: (gate) => (gate.key ? <IssueLink issueKey={gate.key} url={gate.url} /> : "(no ticket)"),
    sortValue: (gate) => gate.key,
  },
  { id: "role", header: "Role", cell: (gate) => gate.role, sortValue: (gate) => gate.role },
  { id: "status", header: "Status", cell: (gate) => gate.status ?? "-", sortValue: (gate) => gate.status },
  {
    id: "owner",
    header: "Owner",
    cell: (gate) =>
      gate.unassigned ? (
        <Pill size="sm" active>
          UNASSIGNED
        </Pill>
      ) : (
        gate.owner
      ),
    sortValue: (gate) => [gate.unassigned ? 0 : 1, gate.owner],
  },
  {
    id: "stalled",
    header: "Stalled",
    cell: (gate) => (gate.stalled ? `since ${gate.lastActivity ?? "unknown"}` : "no"),
    sortValue: (gate) => [gate.stalled ? 0 : 1, gate.lastActivity],
  },
  {
    id: "unblocks",
    header: "Unblocks",
    cell: (gate) => gate.unblocks.join(", "),
    sortValue: (gate) => gate.unblocks.length,
    firstDirection: "desc",
  },
  { id: "detail", header: "Detail", cell: (gate) => gate.description },
];

function gateTone(gate: GateRow): TableRowTone | undefined {
  return gate.unassigned || gate.stalled ? "warning" : undefined;
}

function Gates() {
  const table = useSortableTable("gatesSort", DATA.gates, GATE_COLUMNS);
  if (DATA.gates.length === 0) {
    return null;
  }
  return (
    <Stack gap={8}>
      <H2>Where the queue is stuck</H2>
      <Table headers={table.headers} rows={table.cells} rowTone={table.rows.map(gateTone)} striped />
    </Stack>
  );
}

function Decisions() {
  if (DATA.decisions.length === 0) {
    return null;
  }
  return (
    <Card>
      <CardHeader trailing={<Pill size="sm">{DATA.decisions.length}</Pill>}>Needs a decision</CardHeader>
      <CardBody>
        <Stack gap={10}>
          {DATA.decisions.map((row) => (
            <Stack key={row.key} gap={2}>
              <Row gap={8} align="center">
                <IssueLink issueKey={row.key} url={row.url} />
                <Pill size="sm">{row.subState}</Pill>
              </Row>
              {row.items.map((item) => (
                <Text key={item} size="small" tone="secondary">
                  {item}
                </Text>
              ))}
            </Stack>
          ))}
        </Stack>
      </CardBody>
    </Card>
  );
}

function SubStateChart() {
  const theme = useHostTheme();
  const rows = DATA.subStates.filter((row) => row.count > 0);
  if (rows.length === 0) {
    return null;
  }
  return (
    <Stack gap={8}>
      <H3>Classified escalations by ladder sub-state</H3>
      <BarChart
        categories={rows.map((row) => row.label)}
        series={[{ name: "Escalations", data: rows.map((row) => row.count) }]}
        height={200}
      />
      <Text size="small" style={{ color: theme.text.tertiary }}>
        X axis: ladder sub-state. Y axis: escalation count. Source: Jira snapshot, as of {DATA.asOf}.
      </Text>
    </Stack>
  );
}

function escalationStatus(row: EscalationRow): string {
  return row.keepsStatus ? `${row.currentStatus} (keep)` : `${row.currentStatus} -> ${row.recommendedStatus}`;
}

const ESCALATION_COLUMNS: Column<EscalationRow>[] = [
  {
    id: "escalation",
    header: "Escalation",
    cell: (row) => <IssueLink issueKey={row.key} url={row.url} />,
    sortValue: (row) => row.key,
  },
  {
    id: "subState",
    header: "Sub-state",
    cell: (row) => <Pill size="sm">{row.subState}</Pill>,
    sortValue: (row) => row.subState,
  },
  { id: "status", header: "Status now -> recommended", cell: escalationStatus, sortValue: escalationStatus },
  {
    id: "nextGate",
    header: "Next gate",
    cell: (row) => row.nextGate,
    sortValue: (row) => (row.nextGate === "none" ? null : row.nextGate),
  },
  { id: "owner", header: "Owner", cell: (row) => row.owner, sortValue: (row) => row.owner },
  {
    id: "confidence",
    header: "Confidence",
    cell: (row) => row.confidence,
    sortValue: (row) => CONFIDENCE_WEIGHT[row.confidence] ?? null,
    firstDirection: "desc",
  },
];

function Escalations() {
  const [tier, setTier] = useCanvasState<string>("tier", "all");
  const [team, setTeam] = useCanvasState<string>("team", "all");
  const tierOptions = useMemo(
    () =>
      Object.keys(SUB_STATE_LABELS)
        .filter((state) => DATA.escalations.some((row) => row.subState === state))
        .map((state) => ({ value: state, label: `${state} - ${SUB_STATE_LABELS[state]}` })),
    [],
  );
  const inTier = DATA.escalations.filter((row) => tier === "all" || row.subState === tier);
  const teams = Array.from(new Set(inTier.map((row) => row.team))).sort();
  const selectedTeam = teams.includes(team) ? team : "all";
  const visible = inTier.filter((row) => selectedTeam === "all" || row.team === selectedTeam);
  const table = useSortableTable("escalationsSort", visible, ESCALATION_COLUMNS);
  if (DATA.escalations.length === 0) {
    return null;
  }
  return (
    <Stack gap={12}>
      <H2>Escalations</H2>
      <Row gap={8} align="center">
        <Select
          value={tierOptions.some((option) => option.value === tier) ? tier : "all"}
          onChange={setTier}
          options={[{ value: "all", label: "All sub-states" }, ...tierOptions]}
        />
        {teams.length > 1 ? (
          <Select
            value={selectedTeam}
            onChange={setTeam}
            options={[{ value: "all", label: "All teams" }, ...teams.map((name) => ({ value: name, label: name }))]}
          />
        ) : null}
      </Row>
      <Table headers={table.headers} rows={table.cells} striped />
      <Stack gap={2}>
        {table.rows.map((row) => (
          <CollapsibleSection
            key={row.key}
            title={`${row.key} - ${row.summary}`}
            count={row.chain.length}
            trailing={<Pill size="sm">{row.rung}</Pill>}
          >
            <Stack gap={4}>
              {row.chain.map((step, index) => (
                <Text key={`${row.key}-${step.key}`} size="small">
                  {index + 1}. {step.key} ({step.role}, {step.status}){step.note ? ` - ${step.note}` : ""}
                </Text>
              ))}
              {row.excluded.length > 0 ? (
                <Text size="small" tone="secondary">
                  Not gating: {row.excluded.join("; ")}
                </Text>
              ) : null}
              {row.flags.length > 0 ? (
                <Text size="small" tone="tertiary">
                  Flags: {row.flags.join(", ")}
                </Text>
              ) : null}
              {row.changesWhen ? (
                <Text size="small" tone="tertiary">
                  Changes when: {row.changesWhen}
                </Text>
              ) : null}
            </Stack>
          </CollapsibleSection>
        ))}
      </Stack>
    </Stack>
  );
}

function Umbrellas() {
  if (DATA.umbrellas.length === 0) {
    return null;
  }
  return (
    <Stack gap={8}>
      <H2>Umbrella trackers</H2>
      {DATA.umbrellas.map((row) => (
        <Card key={row.key}>
          <CardHeader trailing={<Pill size="sm">{row.issueType}</Pill>}>{`${row.key} - ${row.summary}`}</CardHeader>
          <CardBody>
            <Stack gap={4}>
              <Text size="small">
                {row.closed} of {row.total} child issues closed; owner {row.owner}.
              </Text>
              {row.declined.length > 0 ? (
                <Text size="small" tone="secondary">
                  Declined: {row.declined.join(", ")}
                </Text>
              ) : null}
              {row.openChildren.length > 0 ? (
                <Text size="small" tone="secondary">
                  Open: {row.openChildren.join(", ")}
                </Text>
              ) : null}
              {row.linkedDev.length > 0 ? (
                <Text size="small" tone="tertiary">
                  Linked dev: {row.linkedDev.join(", ")}
                </Text>
              ) : null}
            </Stack>
          </CardBody>
        </Card>
      ))}
    </Stack>
  );
}

function backlogStatus(row: BacklogRow): string {
  return row.blocked ? `${row.status} (blocked)` : row.status;
}

const BACKLOG_COLUMNS: Column<BacklogRow>[] = [
  { id: "team", header: "Team", cell: (row) => row.team, sortValue: (row) => row.team },
  {
    id: "ticket",
    header: "Ticket",
    cell: (row) => <IssueLink issueKey={row.key} url={row.url} />,
    sortValue: (row) => row.key,
  },
  {
    id: "priority",
    header: "Priority",
    cell: (row) => row.priority,
    sortValue: (row) => PRIORITY_WEIGHT[row.priority.toLowerCase()] ?? null,
    firstDirection: "desc",
  },
  { id: "status", header: "Status", cell: backlogStatus, sortValue: backlogStatus },
  {
    id: "assignee",
    header: "Assignee",
    cell: (row) => row.assignee,
    sortValue: (row) => [row.assignee === "UNASSIGNED" ? 0 : 1, row.assignee],
  },
  {
    id: "escalations",
    header: "Escalations",
    cell: (row) => row.escalations.join(", "),
    sortValue: (row) => row.escalations.length,
    firstDirection: "desc",
  },
];

function Backlog() {
  const table = useSortableTable("backlogSort", DATA.backlog, BACKLOG_COLUMNS);
  if (DATA.backlog.length === 0) {
    return null;
  }
  return (
    <Stack gap={8}>
      <H2>Dev backlog by team</H2>
      <Table headers={table.headers} rows={table.cells} />
    </Stack>
  );
}

function Footer() {
  if (DATA.dataQuality.length === 0 && DATA.filters.length === 0) {
    return null;
  }
  return (
    <Grid columns={2} gap={24}>
      {DATA.dataQuality.length > 0 ? (
        <Stack gap={4}>
          <H3>Data quality</H3>
          {DATA.dataQuality.map((item) => (
            <Text key={item} size="small" tone="secondary">
              {item}
            </Text>
          ))}
        </Stack>
      ) : null}
      {DATA.filters.length > 0 ? (
        <Stack gap={4}>
          <H3>Jira filters</H3>
          {DATA.filters.map((item) => (
            <Link key={item.label} href={item.url}>
              {item.label}
            </Link>
          ))}
        </Stack>
      ) : null}
    </Grid>
  );
}

export default function EngUatTriageCanvas() {
  const showSide = DATA.decisions.length > 0 || DATA.subStates.some((row) => row.count > 0);
  return (
    <Stack gap={24} style={{ padding: 24 }}>
      <Header />
      <Summary />
      <Gates />
      {showSide ? (
        <Grid columns="3fr 2fr" gap={24} align="start">
          <Decisions />
          <SubStateChart />
        </Grid>
      ) : null}
      <Escalations />
      <Umbrellas />
      <Backlog />
      <Footer />
    </Stack>
  );
}
