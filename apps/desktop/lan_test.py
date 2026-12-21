"""Windows HTTPS acceptance against a private official Mock. Never choose a network adapter."""
import base64
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit

import numpy as np
from playwright.sync_api import expect
import zxingcpp

sys.path.insert(0, str(Path(__file__).resolve().parent))  # python -I
from game_link_test import run, send


def read_qr(host):
    # Decode the rendered canvas, not the underlying invitation or a mocked URL.
    image = host.locator('#lanQr').evaluate('''canvas=>{
      const a=canvas.getContext('2d').getImageData(0,0,canvas.width,canvas.height).data;
      const values=[];for(let i=0;i<a.length;i+=4)values.push(a[i]);
      let s='';for(let j=0;j<values.length;j+=4096)s+=String.fromCharCode(...values.slice(j,j+4096));
      return [canvas.width,btoa(s)];
    }''')
    bits = np.frombuffer(base64.b64decode(image[1]), dtype=np.uint8).reshape(-1, image[0])
    result = zxingcpp.read_barcode(bits)
    assert result is not None
    link = urlsplit(result.text)
    assert link.hostname == '127.0.0.1' and link.scheme == 'https' and link.fragment.startswith('pair=')
    return result.text


def approve(host, client, panel):
    expect(client.locator('#joinProof')).to_have_text(re.compile(r'^\d{6}$'))
    row = host.locator('#deviceList article').last
    expect(row.locator('b')).to_contain_text(client.locator('#joinProof').inner_text())
    row.locator('select').select_option(panel)
    row.get_by_text('允许', exact=True).click()
    expect(client.locator('#join')).to_be_hidden(timeout=5500)
    expect(client.locator('#source')).to_have_text('只读 · 游戏已连接')
    expect(client.locator('main')).to_have_class(panel)


def exercise(host, browser, mock, port, sample):
    expect(host.locator('#connectionDialog')).to_be_visible(timeout=8000)
    send(mock, 'alert')
    host.fill('#port', str(port))
    host.fill('#secret', sample)
    host.click('#connect')
    expect(host.locator('#connectionDialog')).to_be_hidden()
    expect(host.locator('#alert')).to_contain_text('导弹来袭')
    host.click('#settings')
    host.click('#manageDevices')
    expect(host.locator('#lanStart')).to_be_disabled()
    host.select_option('#lanAddress', '127.0.0.1')
    host.check('#lanConfirm')
    host.click('#lanStart')
    expect(host.locator('#lanInvite')).to_be_visible()
    origin = host.locator('#lanOrigin').inner_text()
    assert origin.startswith('https://127.0.0.1:')
    invite = read_qr(host)
    # The release uses an ephemeral test certificate for loopback. No OS trust change.
    phone = browser.new_page(ignore_https_errors=True, viewport={'width': 390, 'height': 844}, has_touch=True)
    tablet = browser.new_page(ignore_https_errors=True, viewport={'width': 1024, 'height': 768}, has_touch=True)
    outsider = browser.new_page(ignore_https_errors=True)
    errors = []
    for page in (phone, tablet, outsider):
        page.set_default_timeout(5000)
        page.on('pageerror', lambda e: errors.append(str(e)))
    outsider.goto(origin)
    expect(outsider.locator('#joinForm')).to_be_visible()
    assert outsider.locator('#secret').count() == 0
    for resource in ('/screen','/trigger','/archive','/lan_manage','/demo.js','/telemetry_fixture.cjs'):
        assert outsider.request.get(origin+resource).status == 404
    manifest = outsider.request.get(origin+'/manifest.webmanifest').json()
    assert manifest['display'] == 'standalone' and manifest['start_url'] == '/'
    for icon in manifest['icons']:
        assert outsider.request.get(origin+icon['src']).headers['content-type'] == 'image/png'
    assert outsider.request.post(origin+'/pair',headers={'origin':'https://example.invalid','x-vega-pair':'invalid'}).status == 403
    phone.goto(invite)
    expect(phone.locator('#joinProof')).not_to_be_empty()
    assert not urlsplit(phone.url).fragment
    assert 'VEGA MOCK' not in phone.locator('body').text_content()
    outsider.goto(invite)
    expect(outsider.locator('#joinText')).to_contain_text('已使用')
    approve(host,phone,'engineering')
    assert phone.locator('[data-action],nav [data-view=deck],nav [data-view=log]').count()==0
    assert not phone.evaluate('document.cookie.includes("vega21")')
    host.locator('#deviceList select').first.select_option('quantum')
    host.click('#lanNew')
    expect(host.locator('#lanInvite')).to_be_visible()
    tablet.goto(origin)
    expect(tablet.locator('#joinForm')).to_be_visible()
    tablet.fill('#joinCode',host.locator('#lanCode').inner_text())
    tablet.click('#joinForm button')
    approve(host,tablet,'flight')
    expect(host.locator('#deviceList select').first).to_have_value('quantum')
    phone.click('nav [data-view=mission]')
    expect(phone.locator('#contract')).to_contain_text('医疗物资')
    expect(phone.locator('#actor')).not_to_contain_text('VEGA-01')
    expect(phone.locator('#actor')).not_to_contain_text('9007199254740993')
    expect(tablet.locator('main.flight')).to_be_visible()
    expect(tablet.locator('#brief-mission')).to_contain_text('医疗物资')
    expect(tablet.locator('#brief-combat')).to_contain_text('导弹来袭')
    expect(tablet.locator('#switches')).to_contain_text('只读副屏')
    expect(tablet.locator('[data-open=deck], [data-action]')).to_have_count(0)
    tablet.click('[data-custom=deck]')
    tablet.select_option('#slot-deck-0', 'engines')
    expect(tablet.locator('[data-custom=mission], #missionSlots')).to_have_count(0)
    tablet.click('#saveOverview')
    expect(tablet.locator('#switchStates > div').first).to_contain_text('引擎')
    expect(tablet.locator('#brief-mission')).to_contain_text('医疗物资')
    expect(tablet.locator('[data-open=deck], [data-action]')).to_have_count(0)
    expect(phone.locator('#contract')).to_contain_text('医疗物资')
    expect(phone.locator('body')).to_have_js_property('scrollWidth',390)
    phone.reload()
    expect(phone.locator('#join')).to_be_hidden()
    expect(phone.locator('#source')).to_have_text('只读 · 游戏已连接')
    expect(phone.locator('main.engineering')).to_be_visible()
    row=host.locator('#deviceList article').first
    row.locator('select').select_option('life')
    row.get_by_text('切换',exact=True).click()
    expect(phone.locator('main.life')).to_be_visible()
    # A temporary network loss must clear this screen without invalidating its approval.
    phone.context.set_offline(True)
    expect(phone.locator('#join')).to_be_visible(timeout=6000)
    expect(phone.locator('#identity')).not_to_contain_text('VEGA MOCK')
    phone.context.set_offline(False)
    expect(phone.locator('#join')).to_be_hidden(timeout=9000)
    expect(phone.locator('main.life')).to_be_visible()
    host.click('#devicesClose')
    for page in (phone,tablet):
        expect(page.locator('#alert')).to_contain_text('导弹来袭')
    expect(phone.locator('main.life')).to_be_visible()
    expect(tablet.locator('main.flight')).to_be_visible()
    host.click('#settings');host.click('#manageDevices')
    host.locator('#deviceList article').first.get_by_text('撤销',exact=True).click()
    expect(phone.locator('#joinForm')).to_be_visible()
    assert 'VEGA MOCK' not in phone.locator('body').text_content()
    expect(tablet.locator('#identity')).to_contain_text('VEGA MOCK')
    host.click('#lanStop')
    expect(host.locator('#lanSetup')).to_be_visible()
    expect(tablet.locator('#join')).to_be_visible()
    assert 'VEGA MOCK' not in tablet.locator('body').text_content()
    assert not errors, errors
    print('PASS: loopback HTTPS, QR/typed code, pending isolation, desktop approval, replay rejection, two SSE displays, reload, assignment, revocation and stop')


if __name__ == '__main__':
    run(exercise)
