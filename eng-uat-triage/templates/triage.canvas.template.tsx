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
import type { TableRowTone, UsageBarSegment } from "cursor/canvas";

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

function Gates() {
  if (DATA.gates.length === 0) {
    return null;
  }
  const tones: Array<TableRowTone | undefined> = DATA.gates.map((gate) =>
    gate.unassigned || gate.stalled ? "warning" : undefined,
  );
  return (
    <Stack gap={8}>
      <H2>Where the queue is stuck</H2>
      <Table
        headers={["Gate", "Role", "Status", "Owner", "Stalled", "Unblocks", "Detail"]}
        rows={DATA.gates.map((gate) => [
          gate.key ? <IssueLink issueKey={gate.key} url={gate.url} /> : "(no ticket)",
          gate.role,
          gate.status ?? "-",
          gate.unassigned ? (
            <Pill size="sm" active>
              UNASSIGNED
            </Pill>
          ) : (
            gate.owner
          ),
          gate.stalled ? `since ${gate.lastActivity ?? "unknown"}` : "no",
          gate.unblocks.join(", "),
          gate.description,
        ])}
        rowTone={tones}
        striped
      />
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
      <Table
        headers={["Escalation", "Sub-state", "Status now -> recommended", "Next gate", "Owner", "Confidence"]}
        rows={visible.map((row) => [
          <IssueLink issueKey={row.key} url={row.url} />,
          <Pill size="sm">{row.subState}</Pill>,
          row.keepsStatus ? `${row.currentStatus} (keep)` : `${row.currentStatus} -> ${row.recommendedStatus}`,
          row.nextGate,
          row.owner,
          row.confidence,
        ])}
        striped
      />
      <Stack gap={2}>
        {visible.map((row) => (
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

function Backlog() {
  if (DATA.backlog.length === 0) {
    return null;
  }
  return (
    <Stack gap={8}>
      <H2>Dev backlog by team</H2>
      <Table
        headers={["Team", "Ticket", "Priority", "Status", "Assignee", "Escalations"]}
        rows={DATA.backlog.map((row) => [
          row.team,
          <IssueLink issueKey={row.key} url={row.url} />,
          row.priority,
          row.blocked ? `${row.status} (blocked)` : row.status,
          row.assignee,
          row.escalations.join(", "),
        ])}
      />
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
