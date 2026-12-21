"""Offline browser acceptance tests for the nine MFD stations."""
from pathlib import Path

from playwright.sync_api import expect, sync_playwright


PANELS = {
    'flight': '#flight', 'combat': '#defence', 'engineering': '#supply',
    'quantum': '#route', 'mission': '#location', 'life': '#vitals',
    'deck': '#keys', 'perf': '#runtime', 'log': '#stats',
}


def moving_hud(page, duration=2400):
    """Profile visible compass changes. The synthetic IPC bridge never contacts a server."""
    page.add_init_script('''
      let since, seq = 0;
      window.__TAURI_INTERNALS__ = { async invoke(name) {
        if(name==='source'){since=performance.now();return;}
        if(name!=='frames')throw Error('unexpected command');
        const wait = since + (seq+1)*50 - performance.now();
        if(wait>0) await new Promise(resolve=>setTimeout(resolve,wait));
        const frames=[];
        const last=Math.max(seq+1,Math.floor((performance.now()-since)/50));
        while(seq<last){
          const i=++seq;
          frames.push({header:{sequence:String(i),game_time_unix_ms:1800000000000+50*i},
            game:{state:3,menu_open:false},actor:{state:{locomotion:3,crew_role:1,seat_name:'pilot',uec_balance:'1'}},
            vehicle:{state:{name:'MOCK',class_name:'MOCK',flight:{state:{gear:1,is_landed:false},
              instruments:{speed:40+i,heading:(330+i)%360,radar_altitude:300+i,vertical_speed_indicator:1}}}}});
        }
        const disconnected=window.scenario==='lost';
        for(const frame of frames){
          const ship=frame.vehicle.state;
          if(window.scenario==='missing')ship.flight.instruments=null;
          if(window.scenario==='threat')ship.annunciators={misl:5};
          if(window.scenario==='landed'){
            ship.flight.state={gear:3,is_landed:true};
            Object.assign(ship.flight.instruments,{radar_altitude:0,vertical_speed_indicator:0,speed:0});
          }
        }
        return {status:disconnected?'disconnected':'connected',generation:1,epoch:1,armed:false,
            frames:disconnected?[]:frames,received:seq,actions:[],action_state:'readonly'};
      }};
    ''')
    page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri())
    page.fill('#secret','offline-fixture')
    page.click('#connect')
    expect(page.locator('#identity')).to_contain_text('MOCK')
    return page.evaluate('''ms=>new Promise(resolve=>{
      const tape=document.querySelector('.tape'),start=performance.now();
      let last='',previous=start,changes=0;
      const intervals=[];
      function sample(){
        const t=performance.now(),image=document.querySelector('.tape').innerHTML;
        if(last!==image){if(last)intervals.push(t-previous);previous=t;last=image;changes++;}
        if(t-start<ms)return requestAnimationFrame(sample);
        intervals.sort((a,b)=>a-b);
        resolve({samples:changes,seconds:(t-start)/1000,p50:intervals[Math.floor(intervals.length*.5)],
          p95:intervals[Math.floor(intervals.length*.95)],maxGap:Math.max(intervals.at(-1)??0,t-previous),
          stable:tape===document.querySelector('.tape')});
      }
      requestAnimationFrame(sample);
    })''',duration)


def exercise_mk2(page):
    page.click('#mk2Toggle')
    keys = page.locator('#keys.mk2')
    expect(keys.locator('button')).to_have_count(15)
    expect(keys.locator('[data-action]')).to_have_count(0)
    page.click('[data-mk2-menu="快捷"]')
    page.click('[data-mk2-menu="飞行"]')
    expect(page.locator('#deckHint')).to_contain_text('首页 / 快捷 / 飞行')
    gear = page.locator('[data-mk2-action=v_toggle_landing_system]')
    expect(gear).to_contain_text('收起')
    gear.evaluate('el => el.click()')
    expect(gear).to_contain_text('收起')
    gear.click()
    expect(gear).to_contain_text('放下')
    page.click('[data-mk2-back]')
    expect(page.locator('#deckHint')).to_contain_text('首页 / 快捷')
    ping = page.locator('[data-mk2-action=v_invoke_ping]')
    expect(ping).to_contain_text('长按')
    expect(ping).to_be_disabled()
    for scene in ['away', 'lost', 'tour', 'landing', 'down']:
        page.select_option('#scene', scene)
        expect(gear).to_be_disabled()
        expect(gear).not_to_contain_text('放下')
    page.select_option('#scene', 'normal')
    expect(gear).to_be_enabled()
    page.click('#mk2Home')
    page.click('[data-mk2-menu="设置"]')
    expect(keys.get_by_text('音量加').locator('..')).to_be_disabled()
    page.click('[data-mk2-menu="油门"]')
    expect(keys.locator('[data-mk2-action=v_deploy_landing_system]')).to_be_disabled()
    expect(keys.locator('[data-mk2-action=v_retract_landing_system]')).to_be_enabled()
    page.click('#mk2Home')
    for menu in ['飞行', '更多飞行', '船体', '弹射']:
        page.click(f'[data-mk2-menu="{menu}"]')
    expect(keys.locator('button')).to_have_count(2)
    expect(keys.locator('[data-mk2-action=v_eject]')).to_be_disabled()
    assert keys.locator(':nth-child(8)').first.get_attribute('data-mk2-action') == 'v_eject'
    page.click('#mk2Toggle')
    quick = page.locator('[data-action=v_toggle_landing_system]')
    expect(quick).to_contain_text('开启')
    quick.click()
    expect(quick).to_contain_text('关闭')
    page.click('nav [data-view=log]')
    assert page.locator('#events').inner_text().count('MK2') == 1
    page.click('nav [data-view=deck]')


def exercise(page):
    errors = []
    page.on('pageerror', lambda exc: errors.append(str(exc)))
    page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri())
    page.wait_for_load_state('networkidle')
    buttons = page.locator('nav button[data-view]')
    expect(buttons).to_have_count(9)
    expect(page.locator('#bearing')).to_contain_text('°', timeout=1500)
    page.select_option('#scene', 'landing')
    expect(page.locator('#approach')).to_be_visible(timeout=1500)
    expect(page.locator('#approach')).to_contain_text('雷达高度')
    page.click('#projectionToggle')
    expect(page.locator('#faces .face').first).to_be_visible()
    expect(page.locator('#approach')).to_be_hidden()
    page.click('#projectionToggle')
    expect(page.locator('#approach')).to_be_visible()
    page.select_option('#scene', 'lost')
    expect(page.locator('#approach')).not_to_be_visible()
    page.select_option('#scene','tour')
    expect(page.locator('#source')).to_contain_text('连续演练')
    page.select_option('#scene','normal')
    page.click('nav [data-view=engineering]')
    expect(page.locator('#supply [data-system]')).to_have_count(9)
    page.select_option('#scene', 'outage')
    page.click('[data-system=weapons]')
    expect(page.locator('#systemDetail')).to_contain_text('未供电')
    expect(page.locator('#busMap [data-node=weapons]')).to_have_attribute('data-state', 'off')
    page.click('#openWrist')
    expect(page.locator('#wrist')).to_be_visible()
    expect(page.locator('#wristData')).to_contain_text('VEGA-01')
    page.keyboard.press('Escape')
    expect(page.locator('#wrist')).not_to_be_visible()
    expect(page.locator('[data-system=weapons]')).to_have_attribute('aria-pressed', 'true')
    page.select_option('#scene','lost')
    expect(page.locator('#busMap [data-node=weapons]')).to_have_attribute('data-state', 'unknown')
    expect(page.locator('#systemDetail')).not_to_contain_text('未供电')
    page.click('#openWrist')
    expect(page.locator('#wristData')).not_to_contain_text('VEGA-01')
    page.click('#closeWrist')
    page.select_option('#scene','normal')
    for width, height in [(1440, 900), (390, 844), (844, 390), (768, 1024), (1280, 720)]:
        page.set_viewport_size({'width': width, 'height': height})
        page.click('#openWrist')
        expect(page.locator('#apps button')).to_have_count(9)
        assert page.locator('#wrist').evaluate('el => el.scrollWidth <= el.clientWidth')
        page.click('#apps [data-app=mission]')
        expect(page.locator('#wrist')).not_to_be_visible()
        expect(page.locator('#location')).to_contain_text('新巴贝奇')
        for button in buttons.all():
            button.click()
            view = button.get_attribute('data-view')
            expect(button).to_have_attribute('aria-current', 'page')
            expect(page.locator(f'main.{view} {PANELS[view]}')).to_be_visible()
            assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), (width, view)
            if view == 'deck':
                page.click('#mk2Toggle')
                assert page.locator('#keys.mk2').evaluate('''grid => {
                    const cells = [...grid.children].map(k => k.getBoundingClientRect());
                    return cells.length === 15 && new Set(cells.map(k => k.x)).size === 5 &&
                        new Set(cells.map(k => k.y)).size === 3 && grid.scrollWidth <= grid.clientWidth &&
                        document.documentElement.scrollWidth <= innerWidth;
                }'''), width
                page.click('#mk2Toggle')
            if width >= 1280 and view == 'flight':
                assert page.evaluate('document.querySelector("nav").getBoundingClientRect().bottom <= innerHeight')
    page.keyboard.press('m')
    expect(page.locator('#wrist')).to_be_visible()
    page.keyboard.press('m')
    expect(page.locator('#wrist')).not_to_be_visible()
    page.click('#follow')
    for scene, view in [('alert', 'combat'), ('travel', 'quantum'), ('away', 'life'),
                        ('lost', 'perf'), ('normal', 'flight')]:
        page.select_option('#scene', scene)
        expect(page.locator('nav [aria-current]')).to_have_attribute('data-view', view)
        expect(page.locator(f'main.{view} {PANELS[view]}')).to_be_visible()
    for scene, count in [('bubble', 1), ('dual', 2), ('normal', 4)]:
        page.select_option('#scene', scene)
        expect(page.locator('#faces .face')).to_have_count(count)
    page.click('nav [data-view=deck]')
    exercise_mk2(page)
    page.click('#edit')
    page.click('[data-action=v_lights]')
    page.click('[data-action=v_toggle_landing_system]')
    page.click('#edit')
    expect(page.locator('#keys button').first).to_have_attribute('data-action', 'v_lights')
    page.select_option('#scene', 'dual')
    expect(page.locator('#keys button').first).to_have_attribute('data-action', 'v_toggle_landing_system')
    page.select_option('#scene', 'alert')
    expect(page.locator('main.deck')).to_be_visible()
    expect(page.locator('#alert')).to_contain_text('导弹来袭')
    decoy = page.locator('[data-action=demo_decoy]')
    expect(decoy).to_contain_text('48')
    decoy.click()
    expect(decoy).to_contain_text('47')
    page.select_option('#scene', 'lost')
    expect(decoy).to_be_disabled()
    expect(decoy).not_to_contain_text('47')
    page.keyboard.press('9')
    expect(page.locator('#events')).to_contain_text('模拟已执行')
    page.click('#freeze')
    page.locator('#cursor').press('Home')
    expect(page.locator('#cursor')).to_have_value('0')
    expect(page.locator('#point')).to_contain_text('雷达高度')
    assert not errors, errors


if __name__ == '__main__':
    with sync_playwright() as pw:
        browser = pw.chromium.launch(headless=True)
        try:
            exercise(browser.new_page())
            display = browser.new_page(viewport={'width': 1440, 'height': 900}, reduced_motion='no-preference')
            result = moving_hud(display, 5000)
            print('20 Hz synthetic HUD:', result)
            # Leave headroom for CI jitter, but merely presenting the 20 Hz samples must fail.
            assert result['stable'] and (result['samples'] - 1) / result['seconds'] >= 30, result
            assert result['p95'] < 60 and result['maxGap'] < 200, result
            display.click('nav [data-view=flight]')
            display.evaluate("window.scenario='missing'")
            expect(display.locator('#degrees')).to_have_text('—')
            expect(display.locator('#velocity')).to_have_text('—')
            display.evaluate("window.scenario='threat'")
            expect(display.locator('#alert')).to_contain_text('导弹来袭')
            display.evaluate("window.scenario='landed'")
            expect(display.locator('#touchdown')).to_be_visible()
            expect(display.locator('#landingRadar')).to_have_text('0.0')
            expect(display.locator('#velocity')).to_have_text('0')
            display.evaluate("window.scenario='lost'")
            expect(display.locator('#source')).to_have_text('服务未连接')
            expect(display.locator('#approach')).to_be_hidden()
            expect(display.locator('#velocity')).to_have_text('—')
        finally:
            browser.close()
