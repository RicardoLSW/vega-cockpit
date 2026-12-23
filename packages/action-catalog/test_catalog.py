import json
import unittest

import vega_catalog as catalog


class CatalogTest(unittest.TestCase):
    def setUp(self):
        self.data = catalog.load()

    def test_stardeck_projection(self):
        pages, glyphs, actions, hardware = catalog.mk2(self.data)
        self.assertEqual((len(pages), len(glyphs), len(actions), len(hardware)), (29, 210, 175, 6))
        self.assertEqual(actions[pages['飞行'][8]], 'v_toggle_landing_system')
        self.assertEqual(pages['油门'][0], '返回')
        self.assertEqual(hardware['音量减'], ('multimedia', 6))
        self.assertEqual(hardware['亮度三'], ('keybrightness', 3))

    def test_bad_hardware_and_unrenderable_label_fail_preflight(self):
        for change in ({'kind': 'keybrightnes'}, {'actionIdx': '3'}, {'actionIdx': 9}, {'actionIdx': None}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                data = catalog.load()
                data['hardware']['亮度三'].update(change)
                catalog.mk2(data)
        self.data['actions']['v_lights']['label'] = '灯'
        with self.assertRaises(ValueError):
            catalog.mk2(self.data)

    def test_bad_layouts_are_rejected_before_writing_profiles(self):
        for slot in ({'menu': '飞行'}, {'action': 'missing'}, {'action': 'v_eject'},
                     {'hardware': 'missing'}, {'parent': True}, {'action': 'v_lights', 'menu': '视角'}):
            with self.subTest(slot=slot), self.assertRaises(ValueError):
                self.data['menus']['飞行']['rows'][1][3] = slot
                catalog.mk2(self.data)

    def test_protection_cannot_be_removed_or_replaced_with_holdable(self):
        action = self.data['actions']['v_self_destruct']
        action.pop('holdToConfirm')
        action['holdable'] = True
        with self.assertRaises(ValueError):
            catalog.mk2(self.data)

    def test_unknown_or_protected_desktop_keys_are_rejected(self):
        for name in ['not_a_game_action', *catalog.PROTECTED]:
            with self.subTest(name=name), self.assertRaises(ValueError):
                data = catalog.load()
                data['desktop'][name] = ['测试', 'lights']
                catalog.mk2(data)

    def test_plugin_metadata_must_agree_before_export(self):
        rows = [{'name': key, 'holdable': value.get('holdable', False),
                 'hold_to_confirm': value.get('holdToConfirm', False)}
                for key, value in self.data['actions'].items()]
        names = {row['name'] for row in rows}
        self.assertEqual(len(catalog.verify_plugin(self.data, names, rows)), 175)
        for bad in (rows[:-1], rows + rows[:1]):
            with self.assertRaises(ValueError):
                catalog.verify_plugin(self.data, names, bad)
        for key, flag in [('v_eject', 'hold_to_confirm'), ('v_invoke_ping', 'holdable')]:
            changed = [{**row, flag: False} if row['name'] == key else row for row in rows]
            with self.assertRaises(ValueError):
                catalog.verify_plugin(self.data, names, changed)

    def test_desktop_metadata_is_current_and_cannot_break_out_of_script(self):
        html = catalog.WEB.read_text(encoding='utf8')
        self.assertEqual(catalog.embed(html, self.data), html)
        self.data['desktop']['v_lights'][0] = '</script><script>bad()</script>'
        output = catalog.embed(html, self.data)
        self.assertEqual(html.count('</script>'), output.count('</script>'))
        payload = output.split(catalog.START)[1].split('</script>')[0]
        metadata = json.loads(payload)
        self.assertEqual(metadata['feedback'], self.data['desktop'])
        self.assertEqual(set(metadata['labels']), set(self.data['actions']) | set(self.data['desktopLabels']))
        self.assertEqual(set(metadata['protected']), set(catalog.DESKTOP_PROTECTED))
        for key, label in catalog.PROTECTED.items():
            self.assertEqual(metadata['labels'][key], label)
