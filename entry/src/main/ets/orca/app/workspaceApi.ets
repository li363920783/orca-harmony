/** Workspace mutations the detail page owns: display-name rename over `worktree.set`. */
import { OrcaRpcClient } from '../protocol/rpc';

class DisplayNameParams {
  worktree: string = '';
  displayName: string = '';
}

/** Hosts accept a partial `worktree.set`; only the changed field is sent. */
export async function renameWorkspace(client: OrcaRpcClient, worktreeId: string,
  displayName: string, executionHost?: string): Promise<void> {
  const params = new DisplayNameParams();
  params.worktree = 'id:' + worktreeId;
  params.displayName = displayName;
  await client.call<Object>('worktree.set', params, executionHost);
}