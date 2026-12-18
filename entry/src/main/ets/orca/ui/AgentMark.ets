import { StateMark, stateHasBadge } from './StatusDot';

/**
 * Shared agent mark. Every agent id renders its own brand icon ported from the Android app
 * (inline SVG paths for Claude/Codex/Pi/OMP/Aider/OpenCode Go/MiniMax, bundled favicons for the
 * rest). Unknown ids fall back to a neutral terminal glyph instead of a letter or emoji.
 */

function normalizedAgentId(agent: string): string {
  const lower = agent.toLowerCase().trim();
  if (lower === 'claude' || lower.startsWith('claude') || lower === 'anthropic') {
    return 'claude';
  }
  if (lower === 'codex' || lower === 'openai' || lower === 'gpt') {
    return 'codex';
  }
  if (lower === 'opencode2' || lower === 'opencode 2') {
    return 'opencode';
  }
  if (lower === 'qoder cli') {
    return 'qoder';
  }
  if (lower === 'qoder cli china') {
    return 'qoder-cn';
  }
  if (lower === 'deepseek harness' || lower === 'deepseek-harness') {
    return 'dsh';
  }
  if (lower === 'github copilot') {
    return 'copilot';
  }
  if (lower === 'charm') {
    return 'crush';
  }
  if (lower === 'auggie') {
    return 'aug';
  }
  if (lower === 'kilocode') {
    return 'kilo';
  }
  if (lower === 'factory droid') {
    return 'droid';
  }
  if (lower === 'mistral vibe') {
    return 'mistral-vibe';
  }
  if (lower === 'qwen code') {
    return 'qwen-code';
  }
  if (lower === 'rovo dev') {
    return 'rovo';
  }
  if (lower === 'autohand code') {
    return 'autohand';
  }
  if (lower === 'mimo code') {
    return 'mimo-code';
  }
  if (lower === 'prime agent') {
    return 'prime-agent';
  }
  if (lower === 'command code') {
    return 'command-code';
  }
  return lower;
}

/** Same agent ids Android's MobileAgentIcon maps to the Claude brand mark; accepts display labels too. */
export function isClaudeAgent(id: string): boolean {
  return normalizedAgentId(id) === 'claude';
}

/** Brand icon for an agent id; unknown ids get the neutral terminal glyph. */
export function agentIconSource(agent: string): Resource {
  switch (normalizedAgentId(agent)) {
    case 'claude': return $r('app.media.agent_claude');
    case 'codex': return $r('app.media.agent_codex');
    case 'codebuddy': return $r('app.media.agent_codebuddy');
    case 'openclaude': return $r('app.media.agent_openclaude');
    case 'autohand': return $r('app.media.agent_autohand');
    case 'opencode': return $r('app.media.agent_opencode');
    case 'opencode-go': return $r('app.media.agent_opencode_go');
    case 'mimo-code': return $r('app.media.agent_mimo_code');
    case 'pi': return $r('app.media.agent_pi');
    case 'omp': return $r('app.media.agent_omp');
    case 'qoder': return $r('app.media.agent_qoder');
    case 'qoder-cn': return $r('app.media.agent_qoder_cn');
    case 'antigravity': return $r('app.media.agent_antigravity');
    case 'aider': return $r('app.media.agent_aider');
    case 'goose': return $r('app.media.agent_goose');
    case 'amp': return $r('app.media.agent_amp');
    case 'kilo': return $r('app.media.agent_kilo');
    case 'kiro': return $r('app.media.agent_kiro');
    case 'crush': return $r('app.media.agent_crush');
    case 'aug': return $r('app.media.agent_aug');
    case 'cline': return $r('app.media.agent_cline');
    case 'codebuff': return $r('app.media.agent_codebuff');
    case 'freebuff': return $r('app.media.agent_freebuff');
    case 'command-code': return $r('app.media.agent_command_code');
    case 'continue': return $r('app.media.agent_continue');
    case 'cursor': return $r('app.media.agent_cursor');
    case 'droid': return $r('app.media.agent_droid');
    case 'kimi': return $r('app.media.agent_kimi');
    case 'mistral-vibe': return $r('app.media.agent_mistral_vibe');
    case 'qwen-code': return $r('app.media.agent_qwen_code');
    case 'rovo': return $r('app.media.agent_rovo');
    case 'hermes': return $r('app.media.agent_hermes');
    case 'openclaw': return $r('app.media.agent_openclaw');
    case 'copilot': return $r('app.media.agent_copilot');
    case 'grok': return $r('app.media.agent_grok');
    case 'devin': return $r('app.media.agent_devin');
    case 'ante': return $r('app.media.agent_ante');
    case 'trae': return $r('app.media.agent_trae');
    case 'muse': return $r('app.media.agent_muse');
    case 'zcode': return $r('app.media.agent_zcode');
    case 'prime-agent': return $r('app.media.agent_prime_agent');
    case 'dsh': return $r('app.media.agent_dsh');
    case 'jcode': return $r('app.media.agent_jcode');
    case 'minimax': return $r('app.media.agent_minimax');
    default: return $r('app.media.agent_terminal');
  }
}

/** Single-wash SVGs take the theme ink so they read in light and dark without a tile. */
export function isMonoAgent(agent: string): boolean {
  const id = normalizedAgentId(agent);
  return id === 'codex' || id === 'pi' || id === 'aider';
}

@ComponentV2
export struct AgentMark {
  @Param agent: string = '';
  @Param markSize: number = 14;

  build() {
    if (isMonoAgent(this.agent)) {
      Image(agentIconSource(this.agent))
        .width(this.markSize)
        .height(this.markSize)
        .objectFit(ImageFit.Contain)
        .fillColor($r('app.color.ink'))
    } else {
      Image(agentIconSource(this.agent))
        .width(this.markSize)
        .height(this.markSize)
        .objectFit(ImageFit.Contain)
        .borderRadius(Math.max(3, Math.round(this.markSize * 0.24)))
    }
  }
}

/**
 * Agent brand mark with a state badge on its lower-right corner. Working spins a green ring,
 * waiting/blocked/done carry their semantic glyph; idle rows stay a clean brand mark.
 */
@ComponentV2
export struct AgentStatusMark {
  @Param agent: string = '';
  @Param state: string = '';
  @Param markSize: number = 20;

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      AgentMark({ agent: this.agent, markSize: this.markSize })
      if (stateHasBadge(this.state)) {
        Stack() {
          StateMark({ state: this.state, diameter: 6 })
        }
        .width(15)
        .height(15)
        .borderRadius(7.5)
        .backgroundColor($r('app.color.raised'))
        .alignContent(Alignment.Center)
        .offset({ x: 4, y: 4 })
      }
    }
    .width(this.markSize + 6)
    .height(this.markSize + 6)
  }
}