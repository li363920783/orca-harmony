/**
 * Usage totals for the phone's 使用情况 tab: `stats.summary` per connected computer.
 * Directly paired computers answer over their own socket; relay servers answer through
 * the paired desktop with their `runtime:<id>` host id as the top-level executionHost
 * (the same hostArg `bots.list` uses). A host without account data answers `{}`;
 * that is "no data yet", and a failed read is a problem string, never a row of zeros.
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from './ConnectionService';
import { hostErrorText } from './hostErrors';
import { OrcaRpcClient } from '../protocol/rpc';
import {
  assembleUsageReport,
  DailyUsageSource,
  dayKeyOf,
  hostRangeFor,
  ProviderUsageInput,
  providerSummaryTokens,
  RANGE_TODAY,
  todayTokensFromDaily,
  UsageBreakdownSource,
  UsageReport,
  usageProviders,
  UsageProviderRef,
  UsageSummarySource
} from './usageMath';

/** `stats.summary` reply; every field is optional because an account-less host sends `{}`. */
interface SummarySource {
  totalAgentsSpawned?: number | null;
  totalPRsCreated?: number | null;
  totalAgentTimeMs?: number | null;
}

interface RpcSummaryReply {
  result?: SummarySource;
}

/** One `mobileRelay.hosts.list` entry: a server the paired desktop relays to this phone. */
interface RelayHostSource {
  hostId?: string;
  label?: string;
  relay?: string;
}

interface RelayHostsResult {
  hosts?: RelayHostSource[];
}

/** One computer's totals. `answered` is false when the host sent no numbers at all. */
export class StatsSummary {
  totalAgentsSpawned: number = 0;
  totalPRsCreated: number = 0;
  totalAgentTimeMs: number = 0;
  answered: boolean = false;
  /** Non-empty when the host could not be read; the page shows 暂无数据 instead of zeros. */
  problem: string = '';
}

/** A computer this tab can ask: `''` is the paired desktop, `runtime:<id>` is another one. */
export class UsageHost {
  key: string = '';
  label: string = '';
  /** True when the call is relayed through the paired desktop, not a socket of its own. */
  relayed: boolean = false;
}

class StatsRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

const RELAY_CAPABILITY: string = 'mobile.desktop-relay.v1';

function textOf(value: string | undefined): string {
  return value !== undefined && value !== null ? value : '';
}

/**
 * Every computer connected right now: the paired desktop, each directly paired link,
 * and the relay servers the desktop itself advertises as ready. Deduped by host id,
 * because a relayed server can also be paired directly.
 */
export async function listUsageHosts(service: ConnectionService): Promise<UsageHost[]> {
  const out: UsageHost[] = [];
  const seen: string[] = [];
  const keys = service.hostKeys();
  for (let i = 0; i < keys.length; i++) {
    const host = new UsageHost();
    host.key = keys[i];
    host.label = service.hostLabel(keys[i]);
    out.push(host);
    seen.push(keys[i]);
  }
  if (!service.isConnected() || service.hostCapabilities('').indexOf(RELAY_CAPABILITY) < 0) {
    return out;
  }
  let hosts: RelayHostSource[] = [];
  try {
    const reply = await service.rpcClient().call<RelayHostsResult>('mobileRelay.hosts.list',
      undefined, undefined, 5000);
    hosts = reply.result.hosts !== undefined && reply.result.hosts !== null ? reply.result.hosts : [];
  } catch (err) {
    // An older desktop may not answer the list: show the computers we do know about.
    return out;
  }
  for (let i = 0; i < hosts.length; i++) {
    const hostId = textOf(hosts[i].hostId);
    if (hostId.length === 0 || hosts[i].relay !== 'ready' || seen.indexOf(hostId) >= 0) {
      continue;
    }
    const host = new UsageHost();
    host.key = hostId;
    host.label = textOf(hosts[i].label).length > 0 ? textOf(hosts[i].label) : hostId;
    host.relayed = true;
    out.push(host);
    seen.push(hostId);
  }
  return out;
}

/** Same routing as automationApi: own socket for a direct host, primary client for a relay. */
function resolveRpc(service: ConnectionService, hostId: string): StatsRpc {
  const rpc = new StatsRpc();
  if (hostId.length === 0) {
    rpc.client = service.rpcClient();
    return rpc;
  }
  if (service.hasDirectSocket(hostId)) {
    rpc.client = service.rpcClient(hostId);
    return rpc;
  }
  rpc.client = service.rpcClient();
  rpc.executionHost = hostId;
  return rpc;
}

function numOf(value: number | null | undefined): number {
  return value !== undefined && value !== null ? value : 0;
}

function problemOf(err: Object): string {
  return hostErrorText(err);
}

/** One host's totals; an unreachable host comes back with `answered: false` and `problem`. */
export async function readStatsSummary(service: ConnectionService,
  hostId: string): Promise<StatsSummary> {
  const out = new StatsSummary();
  let rpc = new StatsRpc();
  try {
    rpc = resolveRpc(service, hostId);
  } catch (err) {
    out.problem = '未连接：' + problemOf(err);
    return out;
  }
  const client = rpc.client;
  if (client === undefined) {
    out.problem = '未连接';
    return out;
  }
  let reply: RpcSummaryReply;
  try {
    reply = await client.call<SummarySource>('stats.summary', undefined, rpc.executionHost, 20000);
  } catch (err) {
    const raw = err instanceof Error ? err.message : '';
    const lower = raw.toLowerCase();
    // A relay that never answers is a timeout in the RPC layer; keep the English out of the card.
    if (raw.indexOf('timeout') >= 0) {
      out.problem = '读取超时，这台电脑可能没有响应；下拉可重试。';
    } else if (lower.indexOf('only this computer') >= 0 || lower.indexOf('relayed') >= 0) {
      out.problem = '当前配对方式不支持读取中继电脑的使用情况，请直接与这台电脑配对。';
    } else if (lower.indexOf('not available to mobile') >= 0 || lower.indexOf('forbidden') >= 0
      || lower.indexOf('permission') >= 0) {
      out.problem = '当前配对方式不允许手机读取使用情况，请用 orca pair 的运行时配对链接重新连接。';
    } else {
      out.problem = '读取使用情况失败：' + problemOf(err);
    }
    return out;
  }
  const result = reply.result;
  if (result === undefined || result === null) {
    return out;
  }
  out.totalAgentsSpawned = numOf(result.totalAgentsSpawned);
  out.totalPRsCreated = numOf(result.totalPRsCreated);
  out.totalAgentTimeMs = numOf(result.totalAgentTimeMs);
  out.answered = (result.totalAgentsSpawned !== undefined && result.totalAgentsSpawned !== null)
    || (result.totalPRsCreated !== undefined && result.totalPRsCreated !== null)
    || (result.totalAgentTimeMs !== undefined && result.totalAgentTimeMs !== null);
  return out;
}

// ---- token usage: host `usage.call` (src/main/runtime/rpc/methods/host-management/usage-analytics.ts) ----

const USAGE_SCOPE: string = 'orca';
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
/** Summary/breakdown refresh scans on the host, so give each call a generous budget. */
const USAGE_TIMEOUT_MS: number = 60000;

class UsageBasicQuery {
  scope: string = USAGE_SCOPE;
  range: string = '';

  constructor(range: string) {
    this.range = range;
  }
}

class UsageBreakdownQuery {
  scope: string = USAGE_SCOPE;
  range: string = '';
  kind: string = 'model';

  constructor(range: string) {
    this.range = range;
  }
}

class UsageCallBody {
  method: string = '';
  params: Object = new UsageBasicQuery('7d');

  constructor(method: string, params: Object) {
    this.method = method;
    this.params = params;
  }
}

function rawErrorText(err: Object): string {
  return err instanceof Error ? err.message : '';
}

/**
 * `usage.call` needs the host `workspace` permission and is absent from the mobile-scope
 * allowlist, so a `--mobile` QR pairing refuses it; say that instead of leaking the English.
 */
function usageProblemOf(err: Object): string {
  const lower = rawErrorText(err).toLowerCase();
  if (lower.indexOf('only this computer') >= 0 || lower.indexOf('relayed') >= 0) {
    return '当前配对方式不支持读取中继电脑的 token 用量，请直接与这台电脑配对。';
  }
  if (lower.indexOf('not available to mobile') >= 0 || lower.indexOf('forbidden') >= 0
    || lower.indexOf('permission') >= 0) {
    return '当前配对方式不允许手机读取 token 用量，请用 orca pair 的运行时配对链接重新连接。';
  }
  if (lower.indexOf('usage analytics are not available') >= 0) {
    return '这台电脑上的 Orca 版本还不支持 token 用量统计。';
  }
  if (lower.indexOf('usage service is stopping') >= 0) {
    return '电脑上的用量服务正在停止，稍后重试。';
  }
  if (lower.indexOf('not supported') >= 0) {
    return '这台电脑暂不支持读取该时间段的 token 用量。';
  }
  return hostErrorText(err);
}

async function usageCall<T>(client: OrcaRpcClient, executionHost: string | undefined,
  method: string, params: Object): Promise<T | undefined> {
  const reply = await client.call<T>('usage.call', new UsageCallBody(method, params),
    executionHost, USAGE_TIMEOUT_MS);
  return reply.result;
}

/** The RPC layer turns a missing result into `{}`; do not read that as a real all-zero answer. */
function summaryLooksReal(summary: UsageSummarySource): boolean {
  return (summary.inputTokens !== undefined && summary.inputTokens !== null)
    || (summary.outputTokens !== undefined && summary.outputTokens !== null)
    || (summary.totalTokens !== undefined && summary.totalTokens !== null)
    || (summary.cacheReadTokens !== undefined && summary.cacheReadTokens !== null)
    || (summary.cacheWriteTokens !== undefined && summary.cacheWriteTokens !== null);
}

async function readProviderUsage(client: OrcaRpcClient, executionHost: string | undefined,
  provider: UsageProviderRef, rangeKey: string): Promise<ProviderUsageInput> {
  const input = new ProviderUsageInput();
  input.id = provider.id;
  input.label = provider.label;
  const range = hostRangeFor(rangeKey);
  if (rangeKey === RANGE_TODAY) {
    const todayKey = dayKeyOf(new Date());
    try {
      const dailyRows = await usageCall<DailyUsageSource[]>(client, executionHost,
        provider.prefix + ':getDaily', new UsageBasicQuery(range));
      if (dailyRows === undefined || dailyRows === null || !Array.isArray(dailyRows)) {
        input.totalError = '返回数据为空。';
        hilog.warn(DOMAIN, TAG, 'usage daily %{public}s range=%{public}s empty',
          provider.id, range);
      } else {
        input.totalAnswered = true;
        input.totalTokens = todayTokensFromDaily(provider.id, dailyRows, todayKey);
        hilog.info(DOMAIN, TAG, 'usage daily %{public}s range=%{public}s today=%{public}s total=%{public}d raw=%{public}s',
          provider.id, range, todayKey, input.totalTokens, JSON.stringify(dailyRows));
      }
    } catch (err) {
      input.totalError = usageProblemOf(err);
      hilog.warn(DOMAIN, TAG, 'usage daily %{public}s range=%{public}s failed=%{public}s',
        provider.id, range, rawErrorText(err));
    }
    input.breakdownNote = '该版本宿主未提供按天的模型分布，切换到 7 天或一个月可查看。';
    hilog.info(DOMAIN, TAG, 'usage breakdown %{public}s today skipped',
      provider.id);
    return input;
  }
  try {
    const summary = await usageCall<UsageSummarySource>(client, executionHost,
      provider.prefix + ':getSummary', new UsageBasicQuery(range));
    if (summary === undefined || summary === null || !summaryLooksReal(summary)) {
      input.totalError = '返回数据为空。';
      hilog.warn(DOMAIN, TAG, 'usage summary %{public}s range=%{public}s empty',
        provider.id, range);
    } else {
      input.totalAnswered = true;
      input.totalTokens = providerSummaryTokens(provider.id, summary);
      hilog.info(DOMAIN, TAG, 'usage summary %{public}s range=%{public}s total=%{public}d raw=%{public}s',
        provider.id, range, input.totalTokens, JSON.stringify(summary));
    }
  } catch (err) {
    input.totalError = usageProblemOf(err);
    hilog.warn(DOMAIN, TAG, 'usage summary %{public}s range=%{public}s failed=%{public}s',
      provider.id, range, rawErrorText(err));
  }
  try {
    const rows = await usageCall<UsageBreakdownSource[]>(client, executionHost,
      provider.prefix + ':getBreakdown', new UsageBreakdownQuery(range));
    if (rows === undefined || rows === null || !Array.isArray(rows)) {
      input.breakdownError = '返回数据为空。';
      hilog.warn(DOMAIN, TAG, 'usage breakdown %{public}s range=%{public}s empty',
        provider.id, range);
    } else {
      input.breakdownAnswered = true;
      input.breakdownRows = rows;
      hilog.info(DOMAIN, TAG, 'usage breakdown %{public}s range=%{public}s rows=%{public}d top=%{public}s',
        provider.id, range, rows.length, JSON.stringify(rows.slice(0, 3)));
    }
  } catch (err) {
    input.breakdownError = usageProblemOf(err);
    hilog.warn(DOMAIN, TAG, 'usage breakdown %{public}s range=%{public}s failed=%{public}s',
      provider.id, range, rawErrorText(err));
  }
  return input;
}

function failedUsageReport(rangeKey: string, problem: string): UsageReport {
  const report = new UsageReport();
  report.rangeKey = rangeKey;
  report.problem = problem;
  return report;
}

/**
 * Token totals plus model ranking for one computer and one range. Total and breakdown are
 * read per provider; a provider that fails becomes a warning while the rest still answer.
 */
export async function readUsageReport(service: ConnectionService, hostId: string,
  rangeKey: string): Promise<UsageReport> {
  let rpc = new StatsRpc();
  try {
    rpc = resolveRpc(service, hostId);
  } catch (err) {
    return failedUsageReport(rangeKey, '未连接：' + problemOf(err));
  }
  const client = rpc.client;
  if (client === undefined) {
    return failedUsageReport(rangeKey, '未连接');
  }
  const providers = usageProviders();
  const jobs: Promise<ProviderUsageInput>[] = [];
  for (let i = 0; i < providers.length; i++) {
    jobs.push(readProviderUsage(client, rpc.executionHost, providers[i], rangeKey));
  }
  const inputs = await Promise.all(jobs);
  return assembleUsageReport(rangeKey, inputs);
}