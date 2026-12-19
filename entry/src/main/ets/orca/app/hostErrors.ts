/**
 * The host's refusals, said in Chinese.
 *
 * The RPC layer throws `code + ': ' + message` (`orca/protocol/rpc.ts`), so every page that
 * printed `err.message` showed the user the host's English. Classify by the code prefix — never
 * by the English sentence, which changes with host versions — and leave unknown codes' text
 * alone, because pages like the file preview still match their own codes inside it.
 */

function textOf(err: Object): string {
  return err instanceof Error ? err.message : '';
}

/** The code before the first ':'; empty when the text carries none. */
function codeOf(text: string): string {
  const at = text.indexOf(':');
  return at > 0 ? text.substring(0, at) : '';
}

/** The code before the first ':'; empty when the text carries none. */
export function hostErrorCode(err: Object): string {
  return codeOf(textOf(err));
}

/** The host or an older server does not offer this call at all. */
export function isCapabilityGap(code: string): boolean {
  return code === 'method_not_found'
    || code === 'clientCapabilityMissing'
    || code === 'unsupported';
}

/** The feature exists but is switched off on that computer; nothing is broken. */
export function isSwitchedOff(code: string): boolean {
  return code === 'mcp_servers_off' || code === 'mcp_servers_not_yet';
}

/** The thing the page is looking at is gone: deleted, renamed away, or never created. */
export function isGone(code: string): boolean {
  return code === 'selector_not_found'
    || code === 'selector_ambiguous'
    || code === 'not_found'
    || code === 'bot_not_found'
    || code === 'webhook_not_found'
    || code === 'host_offline'
    || code === 'toolGone'
    || code === 'toolNotFound';
}

/** The socket, not the host, failed: no answer, or the connection dropped. */
function isNetwork(message: string): boolean {
  return message.indexOf('timeout') >= 0
    || message.indexOf('socket error') >= 0
    || message.indexOf('socket closed') >= 0
    || message.indexOf('client closed') >= 0
    || message.indexOf('连接已断开') >= 0;
}

/**
 * A refusal to show the user, for callers that already hold the text rather than an Error
 * (stream envelopes carry `code` and `message` separately). Same rules as hostErrorText.
 */
export function hostText(message: string): string {
  if (message.length === 0) {
    return '未知错误';
  }
  if (message.indexOf('not connected') >= 0 || message.indexOf('no active session') >= 0
    || message.indexOf('未连接') >= 0) {
    return '当前没有连接到电脑，请连接后再试。';
  }
  if (isNetwork(message)) {
    return '连接不稳定，请稍后重试。';
  }
  const code = codeOf(message);
  if (isCapabilityGap(code)) {
    return '这台电脑还不支持这个功能，可能需要更新电脑上的 Orca。';
  }
  if (isSwitchedOff(code)) {
    return '这台电脑上的这个功能没开，开一下就能用。';
  }
  if (isGone(code)) {
    return '这个对象已经不在了，可能已被删除。';
  }
  if (code === 'bot_paused') {
    return '这个机器人已暂停。';
  }
  return message;
}

/** The same, straight from a thrown Error. */
export function hostErrorText(err: Object): string {
  return hostText(textOf(err));
}
