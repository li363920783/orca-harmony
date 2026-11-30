/** Creating a workspace terminal from the phone, over `terminal.create`. */
import { OrcaRpcClient } from '../protocol/rpc';

class TerminalCreateParams {
  worktree: string = '';
  presentation: string = 'background';
  clientMutationId: string = '';
}

interface TerminalCreateRecord {
  handle?: string;
  title?: string;
  agent?: string;
}

interface TerminalCreateReply {
  terminal?: TerminalCreateRecord;
}

export class CreatedTerminal {
  handle: string = '';
  title: string = '';
  agent: string = '';
}

/** Paired viewers create in the background; the caller opens the returned handle itself. */
export async function createTerminal(client: OrcaRpcClient, worktreeId: string,
  executionHost?: string): Promise<CreatedTerminal> {
  const params = new TerminalCreateParams();
  params.worktree = 'id:' + worktreeId;
  params.clientMutationId = 'native-' + Date.now() + '-' + Math.floor(Math.random() * 100000);
  const reply = await client.call<TerminalCreateReply>('terminal.create', params, executionHost);
  const record = reply.result.terminal;
  if (record === undefined || record.handle === undefined || record.handle === null ||
    record.handle.length === 0) {
    throw new Error('主机没有返回终端句柄');
  }
  const out = new CreatedTerminal();
  out.handle = record.handle;
  // The host sends null for untitled terminals; `null.length` used to abort creation here.
  out.title = record.title !== undefined && record.title !== null && record.title.length > 0
    ? record.title : '新终端';
  out.agent = record.agent !== undefined && record.agent !== null ? record.agent : '';
  return out;
}