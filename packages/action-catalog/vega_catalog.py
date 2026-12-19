"""Validate the shared catalog, project MK2 labels and sync the offline page. No SDK or Pillow needed."""

import argparse
import json
from pathlib import Path

SOURCE = Path(__file__).with_name('catalog.json')
WEB = SOURCE.parents[2] / 'apps/desktop/web/index.html'
START = '<script id="catalog" type="application/json">'
# Independent of editable metadata: a renamed flag must not turn these into one-tap keys.
PROTECTED = {'v_eject': '弹射', 'v_self_destruct': '自毁', 'v_jettison_volatile_cargo': '抛货'}


def _unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f'重复键: {key}')
        result[key] = value
    return result


def load():
    return json.loads(SOURCE.read_text(encoding='utf8'), object_pairs_hook=_unique)


def _validate_actions(data):
    if data['version'] != 1:
        raise ValueError('未知动作目录版本')
    actions = data['actions']
    if not PROTECTED.keys() <= actions.keys():
        raise ValueError('缺少必须保护的动作')
    for name, action in actions.items():
        if action.get('holdToConfirm', False) is not (name in PROTECTED):
            raise ValueError(f'确认要求不匹配: {name}')
        if 'feedback' in action and action['feedback'] not in data['feedback']:
            raise ValueError(f'未知反馈字段: {name}')
    bound = set()
    for key, control in data['controls'].items():
        for operation in ('toggle', 'setOn', 'setOff'):
            name = control.get(operation)
            if name is None:
                continue
            action = actions.get(name)
            if (not action or action.get('feedback') != key or name in bound or
                    action.get('holdToConfirm') or action.get('holdable')):
                raise ValueError(f'不允许的模拟按键映射: {key}/{name}')
            bound.add(name)
    if any(store['action'] is not None for store in data['stores'].values()):
        raise ValueError('当前对抗措施只能用于本地演练')


def mk2(data):
    """Resolve stable IDs to the labels expected by the legacy renderer. Validate before creating files."""
    _validate_actions(data)
    menus = data['menus']
    actions = _unique((a['label'], name) for name, a in data['actions'].items())
    # Only the brightness presets and volume controls used in the reviewed MK2 profile.
    supported = {'keybrightness': (2, 3, 4, 5), 'multimedia': (5, 6)}
    hardware = {}
    for label, key in data['hardware'].items():
        kind, index = key['kind'], key['actionIdx']
        if type(index) is not int or index not in supported.get(kind, ()):
            raise ValueError(f'不支持的 MK2 设备键: {label}')
        hardware[label] = kind, index
    glyphs = _unique([
        ('返回', 'back'),
        *((k, m['glyph']) for k, m in menus.items() if k != '首页'),
        *((a['label'], a['glyph']) for a in data['actions'].values()),
        *((k, v['glyph']) for k, v in data['hardware'].items()),
    ])
    for label in glyphs:
        if label == '首页' or not 2 <= len(label) <= 4:
            raise ValueError(f'MK2 短名需要 2–4 字，不能占用首页标记: {label}')
    pages = {}
    for title, menu in menus.items():
        rows = menu['rows']
        if len(rows) != 3 or any(len(row) != 5 for row in rows):
            raise ValueError(f'MK2 菜单必须是 3×5: {title}')
        slots = [slot for row in rows for slot in row]
        keys = []
        for index, slot in enumerate(slots):
            if title != '首页' and index == 0:
                if slot != {'parent': True}:
                    raise ValueError(f'左上角必须返回实际父级: {title}')
                keys.append('返回')
                continue
            if title == '首页' and (not slot or 'menu' not in slot):
                raise ValueError('首页只允许子菜单入口')
            if slot is None:
                keys.append('-')
                continue
            if not isinstance(slot, dict) or len(slot) != 1:
                raise ValueError(f'无效键位: {title}/{index}')
            kind, key = next(iter(slot.items()))
            if kind == 'action' and key in data['actions']:
                if key in PROTECTED and (title != PROTECTED[key] or index != 7 or slots.count(None) != 13):
                    raise ValueError(f'高风险动作必须独占确认页中心: {key}')
                keys.append(data['actions'][key]['label'])
            elif (kind == 'menu' and key in menus) or (kind == 'hardware' and key in hardware):
                keys.append(key)
            else:
                raise ValueError(f'未知键位: {title}/{index}: {slot}')
        pages[title] = keys

    visited = set()

    def visit(name, ancestors):
        if name in ancestors:
            raise ValueError(f'循环菜单: {name}')
        if name not in visited:
            for label in pages[name]:
                if label in pages:
                    visit(label, ancestors | {name})
            visited.add(name)

    visit('首页', set())
    if visited != pages.keys() or set(glyphs) != {k for page in pages.values() for k in page if k != '-'}:
        raise ValueError('存在不可达的菜单或未使用的键')
    return pages, glyphs, actions, hardware


def verify_plugin(data, allowed, rows):
    """Compare installed StarDeck metadata, not a runtime permission check."""
    meta = _unique((row['name'], row) for row in rows)
    if meta.keys() != allowed or not data['actions'].keys() <= allowed:
        raise ValueError('StarDeck 动作表与触发器或 VEGA 目录不一致')
    for name, item in data['actions'].items():
        row = meta[name]
        if (row.get('hold_to_confirm') is not item.get('holdToConfirm', False) or
                row.get('holdable', False) is not item.get('holdable', False)):
            raise ValueError(f'StarDeck 按住或确认语义发生变化: {name}')
    return meta


def embed(html, data):
    if html.count(START) != 1:
        raise ValueError('找不到唯一的离线目录节点')
    before, _, rest = html.partition(START)
    _, end, after = rest.partition('</script>')
    if not end:
        raise ValueError('离线目录节点未闭合')
    payload = json.dumps(data, ensure_ascii=False, separators=(',', ':')).replace('<', r'\u003c')
    return before + START + payload + end + after


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sync-web', action='store_true', help='更新单文件页面内的离线副本')
    args = parser.parse_args()
    catalog = load()
    mk2(catalog)
    current = WEB.read_text(encoding='utf8')
    updated = embed(current, catalog)
    if current != updated:
        if not args.sync_web:
            parser.error('网页内的动作目录过期，请使用 --sync-web')
        WEB.write_text(updated, encoding='utf8', newline='\n')
    print('MK2 catalog OK:', len(catalog['actions']), 'actions,', len(catalog['menus']), 'menus')
