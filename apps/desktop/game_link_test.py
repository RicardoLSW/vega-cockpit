"""Exercise the shipped Windows WebView against a private, synthetic official Mock.

Build the release client and debug desktop_fixture first. Never use a game port or game credentials here.
"""
import os
from pathlib import Path
import secrets
import subprocess
import tempfile
import time

from playwright.sync_api import expect, sync_playwright

TARGET = Path(__file__).resolve().parent / 'src-tauri' / 'target'


def send(mock, command):
    mock.stdin.write(command + '\n')
    mock.stdin.flush()


def counts(mock):
    send(mock, 'counts')
    return tuple(map(int, mock.stdout.readline().split()))


def check_idle(page):
    expect(page.locator('#source')).to_have_text('未连接游戏')
    expect(page.locator('#identity')).not_to_contain_text('VEGA MOCK')
    page.click('nav [data-view=flight]')
    expect(page.locator('#velocity')).to_have_text('—')
    page.click('nav [data-view=deck]')
    expect(page.locator('[data-action], #mk2Toggle')).to_have_count(0)
    page.click('nav [data-view=log]')
    expect(page.locator('#point')).to_have_text('暂无采样')
    expect(page.locator('#events')).to_contain_text('暂无事件')
    page.click('#settings')
    for button in ['#manageDevices', '#share', '#record']:
        expect(page.locator(button)).to_be_disabled()
    page.click('#close')


def exercise(page, browser, mock, port, sample):
    mirror = browser.new_page(viewport={'width': 390, 'height': 844})
    page.set_default_timeout(4500)
    dialog = page.locator('#connectionDialog')
    expect(dialog).to_be_visible(timeout=7000)
    assert page.input_value('#port') == '2942'
    expect(page.locator('#scene, #offline, #mk2Toggle, script[src="demo.js"]')).to_have_count(0)
    expect(page.locator('#disconnect')).to_be_hidden()
    page.click('#dismissLink')
    check_idle(page)
    page.click('#linkButton')
    assert counts(mock) == (0, 0, 0)
    page.fill('#port', '80')
    page.click('#connect')
    expect(page.locator('#linkError')).to_contain_text('1024')
    page.fill('#port', str(port))
    page.click('#connect')
    expect(page.locator('#linkError')).to_contain_text('口令')
    assert counts(mock) == (0, 0, 0)
    page.fill('#secret', secrets.token_hex(16))
    page.click('#connect')
    expect(page.locator('#diagnosis')).to_contain_text('口令')
    assert not page.input_value('#secret')
    expect(page.locator('#source')).to_contain_text('口令')
    assert counts(mock) == (1, 0, 0)

    page.fill('#secret', sample)
    page.click('#connect')
    expect(dialog).to_be_hidden()
    expect(page.locator('#source')).to_contain_text('游戏已连接')
    expect(page.locator('#identity')).to_contain_text('VEGA MOCK 504')
    expect(page.locator('#flight')).to_contain_text('321')
    expect(page.locator('#faces .face')).to_have_count(2)
    expect(page.locator('#scene')).to_be_hidden()
    assert not page.input_value('#secret')
    page.click('#settings')
    page.click('#share')
    expect(page.locator('#url')).to_be_visible()
    address = page.input_value('#url')
    assert address.startswith('http://127.0.0.1:')
    page.click('#close')
    mirror.goto(address)
    expect(mirror.locator('#source')).to_contain_text('只读 · 游戏已连接')
    expect(mirror.locator('#flight')).to_contain_text('321')
    expect(mirror.locator('#linkButton')).to_be_hidden()
    mirror.click('nav [data-view=deck]')
    expect(mirror.locator('#mk2Toggle')).to_be_hidden()
    expect(mirror.locator('[data-action], [data-mk2-action]')).to_have_count(0)
    assert not mirror.evaluate('''async (sample) => {
      const response = await fetch('/screen', {headers:{Authorization:'Bearer '+location.hash.slice(1)}});
      return !response.ok || (await response.text()).includes(sample);
    }''', sample)
    page.click('nav [data-view=mission]')
    expect(page.locator('#actor')).to_contain_text('9007199254740993')
    page.click('nav [data-view=deck]')
    expect(page.locator('[data-action]')).to_have_count(2)
    expect(page.locator('[data-action]:enabled')).to_have_count(0)
    expect(page.locator('[data-action=unmapped_test]')).to_contain_text('unmapped_test')
    page.click('#linkButton')
    expect(page.locator('#linkStats')).to_contain_text('只读')
    streams, lists, triggers = counts(mock)
    assert streams == 2 and lists >= 1 and triggers == 0
    page.click('#disconnect')
    expect(dialog).to_be_hidden()
    check_idle(page)
    expect(mirror.locator('#source')).to_contain_text('断流')
    expect(mirror.locator('#identity')).not_to_contain_text('VEGA MOCK')
    assert counts(mock)[2] == 0
    page.click('#linkButton')
    page.fill('#port', str(port))
    send(mock, 'rescue')
    page.check('#armed')
    page.fill('#secret', sample)
    page.click('#connect')
    expect(dialog).to_be_hidden()
    # The SDK mock snapshots the stream at connection time. Verify durable transitions
    # rather than racing a short window between recovery and entering the pilot seat.
    page.click('#settings')
    page.click('#share')
    expect(page.locator('#url')).to_be_visible()
    mirror.goto(page.input_value('#url'))
    page.click('#close')
    page.click('nav [data-view=log]')
    for screen in (page, mirror):
        if screen is mirror:
            screen.click('nav [data-view=log]')
        history = screen.locator('#events')
        expect(history).to_contain_text('角色倒地')
        expect(history).to_contain_text('恢复行动能力（推断）', timeout=8000)
        expect(history).not_to_contain_text('角色重生')
        expect(screen.locator('#alert')).to_be_hidden()
        screen.click('#follow')
        expect(screen.locator('main.flight')).to_be_visible(timeout=8000)
    page.click('nav [data-view=deck]')
    expect(page.locator('#mk2Toggle')).to_be_hidden()
    expect(page.locator('[data-mk2-action]')).to_have_count(0)
    expect(page.locator('[data-action]')).to_have_count(2)
    expect(page.locator('[data-action=unmapped_test]')).to_contain_text('unmapped_test')
    assert counts(mock)[2] == 0
    page.click('[data-action=v_lights]')
    expect(page.locator('#toast')).to_contain_text('已受理')
    assert counts(mock)[2] == 1
    send(mock, 'expire')
    expect(page.locator('#source')).to_contain_text('口令')
    expect(page.locator('[data-action]')).to_have_count(0)
    expect(page.locator('#identity')).not_to_contain_text('VEGA MOCK')
    assert counts(mock)[0] == 3
    page.click('#linkButton')
    expect(page.locator('#armed')).not_to_be_checked()
    assert not page.input_value('#secret')
    assert not page.evaluate('(s) => [document.body.innerText,JSON.stringify(localStorage),JSON.stringify(sessionStorage)].some(v=>v.includes(s))', sample)


def run(test=exercise):
    with tempfile.TemporaryDirectory(prefix='vega-mock-', ignore_cleanup_errors=True) as data, sync_playwright() as pw:
        # The isolated WebView profile alone does not isolate Windows app-local credentials.
        env = dict(os.environ, VEGA_DISABLE_SAVED_LINK='1', WEBVIEW2_USER_DATA_FOLDER=data,
                   WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS='--remote-debugging-port=0 --remote-debugging-address=127.0.0.1')
        with subprocess.Popen([TARGET / 'debug/examples/desktop_fixture.exe'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as mock:
            sample = secrets.token_hex(24)
            send(mock, sample)
            port = int(mock.stdout.readline())
            assert 1024 <= port <= 65535 and port != 2942
            port_file = Path(data) / 'EBWebView' / 'DevToolsActivePort'
            app = subprocess.Popen([TARGET / 'release/vega-deck.exe'], env=env)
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
                browser = pw.chromium.connect_over_cdp(f'http://127.0.0.1:{debug_port}')
                context = browser.contexts[0]
                page = context.pages[0] if context.pages else context.wait_for_event('page',timeout=5000)
                secondary = pw.chromium.launch(headless=True)
                try:
                    test(page, secondary, mock, port, sample)
                finally:
                    secondary.close()
                print('PASS: Windows release -> WebView2 -> Tauri -> official Mock and back')
            finally:
                if app.poll() is None:
                    app.terminate()
                app.wait(timeout=8)
                send(mock, 'quit')


if __name__ == '__main__':
    run()
