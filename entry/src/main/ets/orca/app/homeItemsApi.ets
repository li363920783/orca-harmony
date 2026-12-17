/**
 * Home todos across all bots. The desktop has no cross-bot aggregate RPC, so this fans out
 * `bots.items.owner.list` per bot in parallel and tolerates single-bot failures.
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from './ConnectionService';
import { BotRow } from './WorkspaceModels';
import {
  BotItemDecisionInfo,
  BotItemInfo,
  BotItemReplyInfo,
  BotItemsOptions,
  readBotItems,
  isItemUnseen,
  isOpenStatus
} from './botItemsApi';
import {
  HOME_ITEMS_LIMIT,
  HomeItemDecisionInfo,
  HomeItemReplyInfo,
  HomeItemRow,
  homeItemSummary,
  rankHomeItems
} from './homeItems';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

export class HomeItemsPage {
  rows: HomeItemRow[] = [];
  total: number = 0;
  needsYou: number = 0;
  botsOk: number = 0;
  botsFailed: number = 0;
}

class BotItemsResult {
  botId: string = '';
  ok: boolean = false;
  rows: HomeItemRow[] = [];
  total: number = 0;
  needsYou: number = 0;
}

/** Converts one parsed item into a home row (decisions included for quick approve). */
export function homeRowFromItem(botId: string, botName: string, hostId: string,
  item: BotItemInfo, unseen: boolean): HomeItemRow {
  const row = new HomeItemRow();
  row.uid = item.uid;
  row.botId = botId;
  row.botName = botName;
  row.hostId = hostId;
  row.number = item.number;
  row.title = item.title;
  row.status = item.status;
  row.questionId = item.questionId;
  row.questionText = item.questionText;
  row.questionGist = item.questionGist;
  row.waitText = item.waitText;
  row.description = item.description;
  row.doneMeans = item.doneMeans;
  row.closeNote = item.closeNote;
  row.snoozedUntil = item.snoozedUntil;
  row.lastActivityAt = item.lastActivityAt;
  row.unseen = unseen;
  row.summary = homeItemSummary(item.questionGist, item.questionText, item.waitText,
    item.description, item.status);
  for (let i = 0; i < item.decisions.length; i++) {
    const src = item.decisions[i];
    const decision = new HomeItemDecisionInfo();
    decision.question = src.question;
    decision.multi = src.multi;
    for (let r = 0; r < src.replies.length; r++) {
      const replySrc = src.replies[r];
      const reply = new HomeItemReplyInfo();
      reply.label = replySrc.label;
      reply.detail = replySrc.detail;
      reply.recommended = replySrc.recommended;
      decision.replies.push(reply);
    }
    row.decisions.push(decision);
  }
  return row;
}

/** Builds the detail page's starting item from a home row. */
export function toBotItem(row: HomeItemRow): BotItemInfo {
  const item = new BotItemInfo();
  item.uid = row.uid;
  item.number = row.number;
  item.title = row.title;
  item.description = row.description;
  item.doneMeans = row.doneMeans;
  item.closeNote = row.closeNote;
  item.status = row.status;
  item.questionId = row.questionId;
  item.questionText = row.questionText;
  item.questionGist = row.questionGist;
  item.waitText = row.waitText;
  item.snoozedUntil = row.snoozedUntil;
  item.lastActivityAt = row.lastActivityAt;
  for (let i = 0; i < row.decisions.length; i++) {
    const src = row.decisions[i];
    const decision = new BotItemDecisionInfo();
    decision.question = src.question;
    decision.multi = src.multi;
    for (let r = 0; r < src.replies.length; r++) {
      const replySrc = src.replies[r];
      const reply = new BotItemReplyInfo();
      reply.label = replySrc.label;
      reply.detail = replySrc.detail;
      reply.recommended = replySrc.recommended;
      decision.replies.push(reply);
    }
    item.decisions.push(decision);
  }
  return item;
}

async function fetchBotRows(service: ConnectionService, bot: BotRow,
  options: BotItemsOptions): Promise<BotItemsResult> {
  const result = new BotItemsResult();
  result.botId = bot.id;
  const startedAt = Date.now();
  try {
    const page = await readBotItems(service, bot.hostId, bot.id, options);
    const seen = page.seenEventId;
    for (let g = 0; g < page.groups.length; g++) {
      const items = page.groups[g].items;
      for (let i = 0; i < items.length; i++) {
        const item = items[i];
        if (!isOpenStatus(item.status)) {
          continue;
        }
        if (item.snoozedUntil > options.now) {
          continue;
        }
        result.rows.push(homeRowFromItem(bot.id, bot.name, bot.hostId, item,
          isItemUnseen(item, seen)));
        result.total++;
        if (item.status === 'needs_you') {
          result.needsYou++;
        }
      }
    }
    result.ok = true;
    hilog.info(DOMAIN, TAG, 'timing home_bot_items bot=%{public}s host=%{public}s ms=%{public}d items=%{public}d total=%{public}d',
      bot.name, bot.hostId.length > 0 ? bot.hostId : 'primary', Date.now() - startedAt,
      result.rows.length, result.total);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'home_bot_items failed bot=%{public}s host=%{public}s ms=%{public}d err=%{public}s',
      bot.name, bot.hostId, Date.now() - startedAt, String(err));
  }
  return result;
}

function defaultOptions(): BotItemsOptions {
  const options = new BotItemsOptions();
  options.now = Date.now();
  return options;
}

/** All open, non-snoozed todos across bots; one bot failing does not empty the section. */
export async function readHomeItems(service: ConnectionService, bots: BotRow[],
  options: BotItemsOptions = defaultOptions()): Promise<HomeItemsPage> {
  const startedAt = Date.now();
  const jobs: Promise<BotItemsResult>[] = [];
  for (let i = 0; i < bots.length; i++) {
    jobs.push(fetchBotRows(service, bots[i], options));
  }
  const results = await Promise.all(jobs);
  const page = new HomeItemsPage();
  const all: HomeItemRow[] = [];
  for (let r = 0; r < results.length; r++) {
    const result = results[r];
    if (result.ok) {
      page.botsOk++;
    } else {
      page.botsFailed++;
    }
    page.total += result.total;
    page.needsYou += result.needsYou;
    for (let i = 0; i < result.rows.length; i++) {
      all.push(result.rows[i]);
    }
  }
  page.rows = rankHomeItems(all, options.now, HOME_ITEMS_LIMIT);
  hilog.info(DOMAIN, TAG, 'timing home_items ms=%{public}d bots=%{public}d ok=%{public}d failed=%{public}d rows=%{public}d total=%{public}d needs=%{public}d',
    Date.now() - startedAt, bots.length, page.botsOk, page.botsFailed, page.rows.length,
    page.total, page.needsYou);
  return page;
}

/** Targeted refresh of one bot's home rows (used right after a home action). */
export async function readBotHomeItems(service: ConnectionService, bot: BotRow,
  options: BotItemsOptions = defaultOptions()): Promise<HomeItemRow[]> {
  const result = await fetchBotRows(service, bot, options);
  return rankHomeItems(result.rows, options.now, HOME_ITEMS_LIMIT);
}
