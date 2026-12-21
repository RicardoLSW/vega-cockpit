"""Windows HTTPS acceptance, synthetic demo only. Never choose a network adapter here."""
import base64
import os
import re
from pathlib import Path
import subprocess
import tempfile
import time
from urllib.parse import urlsplit

import numpy as np
from playwright.sync_api import expect, sync_playwright
import zxingcpp

EXE = Path(__file__).resolve().parent / 'src-tauri/target/release/vega-deck.exe'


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
    expect(client.locator('#source')).to_have_text('只读 · 本地演练')
    expect(client.locator('main')).to_have_class(panel)


def exercise(host, browser):
    expect(host.locator('#connectionDialog')).to_be_visible(timeout=8000)
    host.click('#offline')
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
    for resource in ('/screen','/trigger','/archive','/lan_manage'):
        assert outsider.request.get(origin+resource).status == 404
    manifest = outsider.request.get(origin+'/manifest.webmanifest').json()
    assert manifest['display'] == 'standalone' and manifest['start_url'] == '/'
    for icon in manifest['icons']:
        assert outsider.request.get(origin+icon['src']).headers['content-type'] == 'image/png'
    assert outsider.request.post(origin+'/pair',headers={'origin':'https://example.invalid','x-vega-pair':'invalid'}).status == 403
    phone.goto(invite)
    expect(phone.locator('#joinProof')).not_to_be_empty()
    assert not urlsplit(phone.url).fragment
    assert '苍隼' not in phone.locator('body').text_content()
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
    expect(phone.locator('#actor')).not_to_contain_text('182740')
    expect(tablet.locator('main.flight')).to_be_visible()
    expect(phone.locator('body')).to_have_js_property('scrollWidth',390)
    phone.reload()
    expect(phone.locator('#join')).to_be_hidden()
    expect(phone.locator('#source')).to_have_text('只读 · 本地演练')
    expect(phone.locator('main.engineering')).to_be_visible()
    row=host.locator('#deviceList article').first
    row.locator('select').select_option('life')
    row.get_by_text('切换',exact=True).click()
    expect(phone.locator('main.life')).to_be_visible()
    # A temporary network loss must clear this screen without invalidating its approval.
    phone.context.set_offline(True)
    expect(phone.locator('#join')).to_be_visible(timeout=6000)
    expect(phone.locator('#identity')).not_to_contain_text('苍隼')
    phone.context.set_offline(False)
    expect(phone.locator('#join')).to_be_hidden(timeout=9000)
    expect(phone.locator('main.life')).to_be_visible()
    host.click('#devicesClose')
    host.select_option('#scene','alert')
    for page in (phone,tablet):
        expect(page.locator('#alert')).to_contain_text('导弹来袭')
    expect(phone.locator('main.life')).to_be_visible()
    expect(tablet.locator('main.flight')).to_be_visible()
    host.click('#settings');host.click('#manageDevices')
    host.locator('#deviceList article').first.get_by_text('撤销',exact=True).click()
    expect(phone.locator('#joinForm')).to_be_visible()
    assert '苍隼' not in phone.locator('body').text_content()
    expect(tablet.locator('#identity')).to_contain_text('苍隼')
    host.click('#lanStop')
    expect(host.locator('#lanSetup')).to_be_visible()
    expect(tablet.locator('#join')).to_be_visible()
    assert '苍隼' not in tablet.locator('body').text_content()
    assert not errors, errors
    print('PASS: loopback HTTPS, QR/typed code, pending isolation, desktop approval, replay rejection, two SSE displays, reload, assignment, revocation and stop')


def run():
    with tempfile.TemporaryDirectory(prefix='vega-display-', ignore_cleanup_errors=True) as data, sync_playwright() as pw:
        env = dict(os.environ, WEBVIEW2_USER_DATA_FOLDER=data,
                   WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS='--remote-debugging-port=0 --remote-debugging-address=127.0.0.1')
        port_file = Path(data) / 'EBWebView' / 'DevToolsActivePort'
        app = subprocess.Popen([EXE],env=env)
        try:
            deadline = time.monotonic()+12
            while time.monotonic() < deadline and app.poll() is None:
                try:
                    lines = port_file.read_text(encoding='ascii').splitlines()
                    if len(lines) >= 2 and lines[1].startswith('/devtools/browser/'):
                        debug_port = int(lines[0])
                        break
                except (OSError, ValueError):
                    pass
                time.sleep(.08)
            else:
                raise RuntimeError('Isolated WebView2 did not start')
            desktop = pw.chromium.connect_over_cdp(f'http://127.0.0.1:{debug_port}')
            ctx = desktop.contexts[0]
            page = ctx.pages[0] if ctx.pages else ctx.wait_for_event('page',timeout=5000)
            page.set_default_timeout(5000)
            browser = pw.chromium.launch(headless=True)
            try:
                exercise(page,browser)
            finally:
                browser.close()
        finally:
            if app.poll() is None:
                app.terminate()
            app.wait(timeout=8)


if __name__=='__main__':
    run()
