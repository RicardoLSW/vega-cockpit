"""Exercise the shipped MFD with a test-only synthetic IPC bridge, never a game connection."""
from pathlib import Path

from playwright.sync_api import expect, sync_playwright


PANELS = {
    'flight': '#flight', 'combat': '#defence', 'engineering': '#supply',
    'quantum': '#route', 'mission': '#location', 'life': '#vitals',
    'deck': '#keys', 'perf': '#runtime', 'log': '#stats',
}


def init_bridge(page, script):
    # Adapt the existing synthetic batches to the new snapshot-only desktop IPC contract.
    reference = Path(__file__).with_name('session_fixture.cjs').read_text(encoding='utf8')
    page.add_init_script(script + '\n;' + reference + r"""
      (() => {
        const invoke = window.__TAURI_INTERNALS__.invoke;
        let session, reads = 0, recording = false;
        const replies = ['无有效回执','请求已受理，状态以遥测为准','未知动作','当前场景不可用',
                         '已限频，请稍后重试','操作失败','不支持长按','操作已被阻止'];
        window.maxReads = 0;
        window.__TAURI_INTERNALS__.invoke = async (name, params) => {
          if (name === 'source') session = new (referenceSession(Vega).Session)();
          if (name === 'trigger') {
            const result = await invoke(name, params);
            session.record('操控', params.name + ' · ' + (replies[result] || '未知回执'));
            return result;
          }
          if (name === 'archive' && ['start','stop','clear'].includes(params.mode)) {
            recording = params.mode === 'start';
            return [];
          }
          if (name !== 'frames') return invoke(name, params);
          const owner = session;
          window.maxReads = Math.max(window.maxReads, ++reads);
          try {
            const {frames, ...batch} = await invoke(name, params);
            if (owner.generation !== batch.generation || batch.status !== 'connected') owner.disconnect();
            owner.generation = batch.generation;
            for (const frame of frames) owner.accept(frame);
            const {state, alarms, history, log, stats, view, trip, incident, dropped} = owner;
            const flags = {recording, sharing: false, lan: false, error: null};
            if (window.delayReads) await new Promise((resolve, reject) => {
              window.releaseRead = (fail) => {
                delete window.releaseRead;
                if (fail) reject(Error('synthetic IPC failure')); else resolve();
              };
            });
            return {...batch, ...flags, snapshot: structuredClone({state, alarms, history, log, stats, view, trip, incident, dropped})};
          } finally { reads--; }
        };
      })();
    """)


def moving_hud(page, duration=2400):
    """Profile visible compass changes. The synthetic IPC bridge never contacts a server."""
    init_bridge(page, '''
      let since, seq = 0;
      window.__TAURI_INTERNALS__ = { async invoke(name, params) {
        if(name==='source'){since=performance.now();return {port:params.request.port};}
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


def shield_switch(page):
    """Drive 20 Hz sample timestamps explicitly so even a one-render false alarm fails."""
    init_bridge(page, '''
      let seq=0, next;
      window.phase=4;
      window.spoken=[];
      window.SpeechSynthesisUtterance=class {constructor(text){this.text=text;}};
      Object.defineProperty(window,'speechSynthesis',{value:{
        getVoices:()=>[{localService:true,lang:'zh-CN'}],
        speak:utterance=>{window.saying=utterance.text; window.spoken.push(utterance.text);},
        cancel:()=>{window.saying=null;}
      }});
      window.__TAURI_INTERNALS__={async invoke(command,params){
        if(command==='source')return {port:params.request.port};
        if(command!=='frames')throw Error('unexpected IPC');
        const samples=await new Promise(resolve=>{
          next=resolve;
          document.documentElement.dataset.readAt=String(seq);
        });
        next=null;
        return {status:'connected',epoch:1,generation:1,actions:[],armed:false,action_state:'readonly',
          frames:samples.map(value=>({header:{sequence:++seq,game_time_unix_ms:1800000000000+seq*50},
            game:{state:3,menu_open:false},actor:{state:{locomotion:3,crew_role:1,seat_name:'pilot'}},
            vehicle:{state:{name:'MOCK',class_name:'mock',quantum_travel:{state:window.phase,eta_seconds:120},
              annunciators:{hit:window.hit?5:1},shields:{level:value,faces:Array(4).fill(value)}}}}))};
      }};
      window.feed=values=>next(values);
    ''')
    sequence = 0

    def feed(*samples):
        nonlocal sequence
        expect(page.locator('html')).to_have_attribute('data-read-at', str(sequence))
        page.evaluate('values=>feed(values)', samples)
        sequence += len(samples)
        expect(page.locator('html')).to_have_attribute('data-read-at', str(sequence))

    page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri(), wait_until='networkidle')
    page.fill('#secret', 'synthetic')
    page.click('#connect')
    feed(1)
    expect(page.locator('main.quantum')).to_be_visible()
    page.evaluate("window.dispatchEvent(new Event('blur'))")
    feed(0, 0, 0, 0)
    page.evaluate("window.dispatchEvent(new Event('focus')); document.dispatchEvent(new Event('visibilitychange'))")
    expect(page.locator('#alert')).to_be_hidden()
    expect(page.locator('main.quantum')).to_be_visible()
    page.click('nav [data-view=flight]')
    expect(page.locator('#faces .face').first).to_contain_text('0%')
    expect(page.locator('.face.danger, .shieldArc.danger')).to_have_count(0)
    feed(0, 0, 1)
    page.click('#follow')
    expect(page.locator('main.quantum')).to_be_visible()
    page.evaluate("document.querySelector('#voice').click()")
    # Deliver each frame separately so even a one-frame switch to combat is visible to the test.
    for _ in range(240):
        feed(0.1)
        expect(page.locator('#alert')).to_be_hidden()
        expect(page.locator('main.quantum')).to_be_visible()
    assert page.evaluate('window.spoken') == ['中文告警已开启']
    page.evaluate('window.phase=2; window.hit=true')
    feed(0.1)
    expect(page.locator('#alert')).to_have_text('舰体受击')
    feed(0.1)
    expect(page.locator('main.combat')).to_be_visible()
    expect(page.locator('#faces .danger')).to_have_count(4)
    expect(page.locator('.shieldArc.danger')).to_have_count(4)
    expect(page.locator('#alert')).to_contain_text('前盾过低')
    assert page.evaluate('window.saying') == '前盾过低'
    page.keyboard.press('m')
    expect(page.locator('dialog[open]')).to_have_count(0)
    page.evaluate('window.phase=3')
    feed(0)
    expect(page.locator('#alert')).not_to_contain_text('盾过低')
    assert page.evaluate('window.saying') is None
    page.keyboard.press('m')
    expect(page.locator('main.quantum')).to_be_visible()
    expect(page.locator('#alert')).to_have_text('舰体受击')
    page.evaluate('window.hit=false; window.phase=4')
    feed(0)
    expect(page.locator('#alert')).to_be_hidden()
    page.click('nav [data-view=combat]')
    expect(page.locator('#faces .face').first).to_contain_text('0%')
    expect(page.locator('.face.danger, .shieldArc.danger')).to_have_count(0)
    page.close()


def select_frame(page, scene):
    page.evaluate('(scene) => window.fixture.select(scene)', scene)
    page.wait_for_function('(scene) => window.delivered === scene', arg=scene)


def test_bridge(page):
    # Only Playwright injects this fixture. No scenario selector or fallback is shipped.
    frames = Path(__file__).with_name('telemetry_fixture.cjs').read_text(encoding='utf8')
    init_bridge(page, '(() => {\n' + frames + '''
      const fixture = window.fixture = new FrameFixture();
      const calls = window.calls = [];
      window.__TAURI_INTERNALS__ = { async invoke(name, params) {
        calls.push(name);
        if (name==='source') return {port:params.request.port};
        if (name==='archive' && params.mode==='read') return [];
        if (name==='trigger') { (window.sent ??= []).push(params); return 1; }
        if (name!=='frames') throw Error('unexpected IPC');
        await new Promise(r=>setTimeout(r,100));
        const frame=fixture.next();
        if (window.stress && frame?.vehicle) {
          const state=frame.vehicle.state;
          state.flight.instruments.speed=177000000;
          state.quantum_travel.destination={display_name:'目的地'.repeat(40)};
          frame.actor.state.tracked_contract.details.title='<b>长标题</b>'.repeat(40);
          frame.actor.state.tracked_contract.details.current_objective.text='目标'.repeat(120);
          frame.game.debug.network.ping_ms=0;
          delete state.power.coolers;
        }
        if (frame?.vehicle && 'radarTest' in window) frame.vehicle.state.flight.instruments.radar_altitude=window.radarTest;
        if (frame?.actor?.state && 'tracked' in window) frame.actor.state.tracked_contract=window.tracked;
        if (window.actorTest && frame?.actor) {
          const {state, vitals} = frame.actor;
          state.uec_balance = '9223372036854775807';
          vitals.hunger = {current: 0, max: 40};
          vitals.thirst = {current: 1, max: 4};
          if (window.actorTest === 'partial') {
            delete state.crime_stat;
            delete state.uec_balance;
            delete state.location;
            delete frame.actor.environment;
            vitals.hunger.max = 0;
          }
        }
        if (window.lawTest && frame?.actor) {
          frame.actor.state.crime_stat=3;
          frame.actor.environment.ambient_radiation_rate=0;
          if (window.noLocation) delete frame.actor.state.location;
          if (window.noEnvironment) delete frame.actor.environment;
        }
        window.delivered=fixture.scene;
        const batch = {status:frame?'connected':'disconnected', generation:1,epoch:1,armed:true,
          frames:frame?[frame]:[],received:fixture.t,actions:frame?[{action_name:'v_toggle_landing_system'},
          {action_name:'v_lights'}, {action_name:'unknown'}]:[],action_state:'ready'};
        if (frame && window.roster) {
          delete batch.actions;
          Object.assign(batch, window.roster);
          // The IPC only includes a snapshot when a new list arrives.
          delete window.roster.actions;
        }
        return batch;
      }};
    })();''')


def life_readouts(page):
    test_bridge(page)
    page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri())
    page.fill('#secret', 'test-only')
    page.click('#connect')
    page.click('nav [data-view=life]')
    expect(page.locator('main.life h2', has_text='角色信息')).to_be_visible()
    crime = page.locator('#actor dt', has_text='犯罪等级').locator('+ dd')
    zone = page.locator('#actor dt', has_text='禁火区').locator('+ dd')
    radiation = page.locator('#environment .figure', has_text='环境辐射率').locator('strong')
    expect(crime).to_have_text('0')
    expect(zone).to_have_text('否')
    expect(radiation).to_have_text('0.020')
    page.click('nav [data-view=mission]')
    expect(page.locator('#location dt', has_text='禁火区').locator('+ dd')).to_have_text('否')
    page.click('nav [data-view=life]')
    select_frame(page, 'away')
    expect(zone).to_have_text('是')
    page.evaluate('window.lawTest = true')
    expect(crime).to_have_text('3')
    expect(radiation).to_have_text('0.000')
    page.evaluate('window.noEnvironment = true')
    expect(radiation).to_have_text('—')
    expect(zone).to_have_text('是')
    page.evaluate('window.noLocation = true; window.noEnvironment = false')
    expect(radiation).to_have_text('0.000')
    expect(zone).to_have_text('—')
    expect(crime).to_have_text('3')
    for scene in ('menu', 'lost'):
        select_frame(page, scene)
        for readout in (crime, zone, radiation):
            expect(readout).to_have_text('—')
        select_frame(page, 'normal')
        expect(crime).to_have_text('3')
    page.close()


def remembered_link(page):
    # Model the native vault across reloads with just the port. Never store the synthetic input.
    saved = None
    commands = []

    def choose(mode, port=None):
        nonlocal saved
        if mode == 'verified':
            saved = port
            return
        commands.append(mode)
        if mode == 'forget':
            saved = None
        if mode == 'startup' and saved == 'corrupt':
            raise ValueError('private diagnostic')
        return {'available': True, 'port': saved if mode in ('startup', 'saved') else port}

    page.expose_function('choose', choose)
    init_bridge(page, '''
      let sequence = 0, pending;
      window.__TAURI_INTERNALS__ = {async invoke(name, params) {
        if(name==='forget_link') {pending=null; return choose('forget');}
        if(name==='source') {
          const {mode, remember, port}=params.request;
          if(mode==='startup' && Object.keys(params.request).length!==1) throw Error('unsafe startup');
          pending=remember?port:null;
          return choose(mode,port);
        }
        if(name!=='frames') throw Error('unexpected IPC');
        await new Promise(resolve=>setTimeout(resolve,50));
        if(window.rejected) {
          const credential=window.rejected;
          if(credential==='forgotten') await choose('verified',null);
          window.rejected=null;
          return {status:'unauthenticated',credential,generation:2,epoch:2,actions:[],frames:[]};
        }
        const credential=pending ? (window.failSave?'save_failed':'saved') : null;
        if (credential==='saved') await choose('verified', pending);
        pending=null;
        return {status:'connected', generation:1,epoch:1,armed:false,actions:[],action_state:'readonly',
          credential,received:++sequence,frames:[{game:{state:1},
            header:{sequence,game_time_unix_ms:1800000000000+sequence*50}}]};
      }};
    ''')
    page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri())
    dialog = page.locator('#connectionDialog')
    expect(page.locator('#rememberLink')).not_to_be_checked()
    expect(page.locator('#rememberLink')).to_be_visible()
    assert commands == ['startup']
    page.fill('#port', '41234')
    page.fill('#secret', 'synthetic-only')
    page.check('#rememberLink')
    page.check('#armed')
    page.click('#connect')
    expect(dialog).to_be_hidden()
    assert not page.evaluate("[document.body.innerText, JSON.stringify(localStorage), JSON.stringify(sessionStorage)].some(x => x.includes('synthetic-only'))")
    page.reload()
    expect(page.locator('#source')).to_have_text('游戏已连接')
    expect(dialog).to_be_hidden()
    page.click('#linkButton')
    expect(page.locator('#endpoint')).to_have_text('127.0.0.1:41234')
    expect(page.locator('#armed')).not_to_be_checked()
    expect(page.locator('#secret')).to_have_value('')
    page.click('#disconnect')
    page.click('#linkButton')
    page.click('#connect')
    expect(dialog).to_be_hidden()
    page.click('#linkButton')
    page.click('#forgetLink')
    expect(page.locator('#secret')).to_be_visible()
    page.reload()
    expect(dialog).to_be_visible()
    expect(page.locator('#source')).to_have_text('未连接游戏')
    assert commands == ['startup', 'manual', 'startup', 'disconnect', 'saved', 'forget', 'startup']
    page.evaluate('window.failSave=true')
    page.fill('#secret', 'synthetic-only')
    page.check('#rememberLink')
    page.click('#connect')
    expect(page.locator('#source')).to_have_text('游戏已连接')
    expect(page.locator('#linkError')).to_contain_text('未保存')
    assert saved is None
    for event in ('forgotten', 'forget_failed'):
        saved = 41234
        page.reload()
        expect(page.locator('#source')).to_have_text('游戏已连接')
        page.click('#linkButton')
        page.evaluate('(event) => window.rejected = event', event)
        expect(page.locator('#secret')).to_be_visible()
        if event == 'forget_failed':
            expect(page.locator('#linkError')).to_contain_text('未能自动删除')
            page.click('#forgetLink')
            expect(page.locator('#forgetLink')).to_be_hidden()
        assert saved is None
    saved = 'corrupt'
    page.reload()
    expect(page.locator('#linkError')).to_contain_text('手动连接')
    expect(dialog).not_to_contain_text('private diagnostic')
    expect(page.locator('#secret')).to_have_value('')
    expect(page.locator('#source')).to_have_text('未连接游戏')
    page.close()


def cockpit_readouts(page):
    test_bridge(page)
    page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri())
    page.fill('#secret', 'test-only')
    page.click('#connect')
    page.click('nav [data-view=flight]')
    core = page.locator('main.flight .core')
    for field in ('bearing', 'velocity', 'radar', 'altitude', 'vertical', 'loadFactor', 'density', 'health'):
        expect(core.locator(f'#{field}')).to_be_visible()
    expect(core.locator('#faces .face').first).to_be_visible()
    expect(core.locator('#density')).to_contain_text('0.18 kg/m³')
    status = page.locator('#brief-person')
    expect(status.locator('dt')).to_have_text(['饱食度', '水分', '犯罪等级', '禁火区', '环境辐射率', '余额'])
    readings = status.locator('dd')
    normal = ['78%', '64%', '0', '否', '0.020', '182740 UEC']
    expect(readings).to_have_text(normal)
    page.evaluate("window.actorTest = 'limits'")
    expect(readings).to_have_text(['0%', '25%', '0', '否', '0.020', '9223372036854775807 UEC'])
    for width, height in [(1280, 720), (768, 1024), (390, 844)]:
        page.set_viewport_size({'width': width, 'height': height})
        assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), width
        expect(status).to_be_visible()
        expect(readings.last).to_be_visible()
        expect(core.locator('#velocity')).to_be_visible()
        assert readings.last.evaluate('el => el.scrollWidth <= el.clientWidth'), width
        if width >= 1280:
            expect(status).to_be_in_viewport(ratio=1)
    page.evaluate("window.actorTest = 'partial'")
    expect(readings).to_have_text(['—', '25%', '—', '—', '—', '—'])
    page.evaluate('window.actorTest = null; window.lawTest = true')
    select_frame(page, 'away')
    expect(readings).to_have_text(['78%', '64%', '3', '是', '0.000', '182740 UEC'])
    for field in ('velocity', 'radar', 'altitude', 'vertical', 'loadFactor'):
        expect(core.locator(f'#{field}')).to_have_text('—')
    page.evaluate('window.lawTest = false')
    for scene in ('menu', 'lost'):
        select_frame(page, scene)
        expect(readings).to_have_text(['—'] * 6)
        select_frame(page, 'normal')
        expect(readings).to_have_text(normal)
    page.set_viewport_size({'width': 1280, 'height': 720})
    page.evaluate('window.radarTest = 3.4028234663852886e38')  # FLT_MAX
    expect(core.locator('#radar')).to_have_text('—')
    expect(core.locator('#altitude')).to_contain_text(' m')
    select_frame(page, 'landing')
    expect(core.locator('#landingRadar')).to_be_visible()
    expect(core.locator('#landingRadar')).to_have_text('—')
    expect(core.locator('#altMark')).to_have_count(0)
    expect(core.locator('#approach')).to_contain_text('雷达高度未知')
    page.evaluate('window.radarTest = 12.5')
    expect(core.locator('#landingRadar')).to_have_text('12.5')
    expect(core.locator('#altMark')).to_be_attached()
    expect(core.locator('#approach')).not_to_contain_text('雷达高度未知')
    page.evaluate('window.radarTest = 1000000')
    expect(core.locator('#landingRadar')).to_have_text('—')
    expect(core.locator('#altMark')).to_have_count(0)
    expect(core.locator('#velocity')).to_be_visible()
    expect(core.locator('#radar')).to_be_hidden()
    assert page.evaluate('document.documentElement.scrollHeight <= innerHeight')
    page.click('#projectionToggle')
    expect(core.locator('#radar')).to_be_visible()
    expect(core.locator('#faces .face').first).to_be_visible()
    page.click('nav [data-view=combat]')
    expect(page.locator('#flight, #brief-person')).to_have_count(0)
    page.close()


def station_layout(page):
    """Desktop selector leaves room for instruments; mobile puts time-critical data first."""
    test_bridge(page)
    page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri())
    page.fill('#secret', 'test-only')
    page.click('#connect')
    expect(page.locator('main.flight')).to_be_visible()
    # Icons are local, decorative, and packaged together with the original asset notice.
    expect(page.locator('#scNotice pre')).to_contain_text('Copyright (c) Cloud Imperium Games')
    assert page.locator('#scIcons').evaluate('''bank => {
        const shapes = new Set(['defs', 'symbol', 'path', 'circle', 'rect', 'line', 'polygon']);
        const attrs = new Set(['id', 'viewBox', 'd', 'transform', 'points', 'fill-rule',
                               'x', 'y', 'width', 'height', 'cx', 'cy', 'r']);
        const ids = [...bank.querySelectorAll('symbol')].map(s => s.id);
        return ids.length > 0 && new Set(ids).size === ids.length &&
            [...bank.querySelectorAll('*')].every(el => shapes.has(el.localName) &&
                el.getAttributeNames().every(name => attrs.has(name))) &&
            [...document.querySelectorAll('.scIcon use')].every(use =>
                ids.some(id => use.getAttribute('href') === '#' + id));
    }''')
    for mark in ('ship', 'weapons', 'health', 'oxygen', 'food', 'water', 'radiation'):
        assert page.locator(f'main use[href="#sc-{mark}"]').first.evaluate('''el => {
            const box = el.getBBox();
            return box.width > 0 && box.height > 0 && !!el.closest('svg[aria-hidden="true"]');
        }'''), mark
    for width, height in [(1280, 720), (1440, 900)]:
        page.set_viewport_size({'width': width, 'height': height})
        nav = page.locator('nav').bounding_box()
        band = page.locator('#flight').bounding_box()
        assert nav['y'] + nav['height'] <= band['y']
        assert band['width'] >= width * 0.9
        assert band['y'] + band['height'] <= page.locator('.vessel').bounding_box()['y']
        expect(page.locator('nav button').last).to_be_in_viewport(ratio=1)
        expect(page.locator('#switches')).to_be_in_viewport(ratio=1)
    # The normal fixture has four faces. Rotation must not collapse their labels onto the ship.
    expect(page.locator('#faces .face')).to_have_count(4)
    expect(page.locator('#arcs .shieldArc')).to_have_count(4)
    for width, height in [(390, 844), (844, 390), (768, 1024)]:
        page.set_viewport_size({'width': width, 'height': height})
        page.wait_for_function('''() => {
            const box = selector => document.querySelector(selector).getBoundingClientRect();
            const ship = box('.shipMark');
            return box('.f0').bottom < ship.top && box('.f1').top > ship.bottom &&
                   box('.f2').right < ship.left && box('.f3').left > ship.right;
        }''')
    page.keyboard.press('9')
    page.set_viewport_size({'width': 390, 'height': 844})
    expect(page.locator('nav [data-view=log]')).to_be_in_viewport(ratio=0.99)
    page.keyboard.press('0')
    expect(page.locator('#follow')).to_have_attribute('aria-pressed', 'true')

    def above_navigation(selector):
        # Intersection with the viewport alone does not exclude the fixed bottom strip.
        expect(page.locator(selector)).to_be_in_viewport(ratio=1)
        page.wait_for_function('''selector => document.querySelector(selector).getBoundingClientRect().bottom
            <= document.querySelector('nav').getBoundingClientRect().top''', arg=selector)

    select_frame(page, 'damage')
    expect(page.locator('main.combat .face.danger')).to_contain_text('后盾')
    above_navigation('.stores')
    above_navigation('.face.danger')
    page.evaluate('window.scrollTo(0, document.body.scrollHeight)')
    expect(page.locator('#alert')).to_be_in_viewport(ratio=1)
    select_frame(page, 'travel')
    expect(page.locator('#route')).to_contain_text('奥丽森')
    above_navigation('#route .figure')
    page.keyboard.press('4')
    select_frame(page, 'lost')
    expect(page.locator('#route')).not_to_contain_text('奥丽森')
    expect(page.locator('#route .figure strong')).to_have_text('—')
    assert 'trigger' not in page.evaluate('calls')
    page.close()


def exercise_overview(page):
    page.click('nav [data-view=flight]')  # Pin the overview through combat and quantum transitions.
    cockpit = page.locator('main.flight')
    expect(cockpit.locator('[data-open]')).to_have_count(7)
    expect(cockpit.locator('[data-action]')).to_have_count(0)
    expect(page.locator('#brief-combat')).to_contain_text('2 / 3')
    expect(page.locator('#brief-engineering [data-power]')).to_have_count(9)
    expect(page.locator('#brief-life')).to_contain_text('98%')
    expect(page.locator('#brief-mission')).to_contain_text('将剩余两箱')
    expect(page.locator('#brief-perf')).to_contain_text('28')
    expect(page.locator('#switches')).to_contain_text('已锁')
    for key in ['combat', 'engineering', 'quantum', 'mission', 'life', 'deck', 'perf']:
        cockpit.locator(f'[data-open={key}]').click()
        expect(page.locator(f'main.{key} {PANELS[key]}')).to_be_visible()
        expect(page.locator('main')).not_to_contain_text('估算')
        expect(page.locator('main')).not_to_contain_text('预计抵达')
        page.click('nav [data-view=flight]')
    assert 'trigger' not in page.evaluate('calls')
    select_frame(page, 'outage')
    expect(page.locator('[data-power=weapons]')).to_have_attribute('data-state', 'off')
    expect(page.locator('#brief-combat')).to_contain_text('0 / 3')
    select_frame(page, 'alert')
    expect(page.locator('#brief-combat')).to_contain_text('导弹来袭')
    for width, height in [(1280, 720), (1366, 768), (1440, 900), (1920, 1080)]:
        page.set_viewport_size({'width': width, 'height': height})
        assert page.evaluate('document.documentElement.scrollHeight <= innerHeight'), (width, height)
        assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), (width, height)
    select_frame(page, 'align')
    expect(page.locator('#brief-quantum')).to_contain_text('校准')
    select_frame(page, 'travel')
    expect(page.locator('#brief-quantum')).to_contain_text('奥丽森')
    expect(page.locator('#brief-quantum')).to_contain_text('Gm')
    page.set_viewport_size({'width': 1280, 'height': 720})
    page.evaluate('window.stress = true')
    expect(page.locator('#speedUnit')).to_have_text('Mm/s')
    expect(page.locator('#velocity')).to_have_text('177')
    expect(page.locator('[data-power=coolers]')).to_have_attribute('data-state', 'unknown')
    expect(page.locator('#brief-mission')).to_contain_text('<b>长标题</b>')
    expect(page.locator('.flightRoute b').last).to_have_text('目的地' * 40)
    expect(page.locator('#brief-perf strong').last).to_have_text('0')
    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth && document.documentElement.scrollHeight <= innerHeight')
    page.evaluate('window.stress = false')
    select_frame(page, 'partial')
    expect(page.locator('#speedUnit')).to_have_text('m/s')
    expect(page.locator('.flightRoute b').last).to_have_text('目的地 —')
    # Missing QT fuel is not an empty tank. The other two live dials remain independent.
    fuel = page.locator('#fuel .fuelDial')
    expect(fuel).to_have_count(3)
    quantum = fuel.filter(has_text='量子燃料')
    expect(quantum.locator('b')).to_have_text('—')
    expect(quantum.locator('path')).to_have_count(0)
    for label in ('氢燃料', '加力储备'):
        expect(fuel.filter(has_text=label).locator('path').first).to_be_visible()
    expect(page.locator('#brief-perf strong')).to_have_text(['—', '—', '—'])
    expect(page.locator('#brief-combat .threats span')).to_have_text(['导弹 —', '受击 —', '接近 —'])
    select_frame(page, 'lost')
    expect(cockpit).to_be_visible()
    expect(cockpit).not_to_contain_text('医疗物资')
    expect(cockpit.locator('.fuelDial path, .shieldArc, .face')).to_have_count(0)
    expect(cockpit.locator('[data-power][data-state=unknown]')).to_have_count(9)
    expect(page.locator('#brief-life')).not_to_contain_text('98%')
    select_frame(page, 'normal')
    page.click('#follow')


def tracked_mission(page):
    # Keep the same cockpit open throughout; no manual reload or station change is needed.
    brief = page.locator('#brief-mission')
    progress = page.locator('#tag-mission')
    expect(brief).to_contain_text('低温医疗物资转运')
    expect(progress).to_have_text('目标 3 / 5')
    page.evaluate('window.tracked = {revision: 2}')
    expect(brief).to_contain_text('正在同步任务详情')
    expect(brief).not_to_contain_text('医疗物资')
    expect(progress).not_to_contain_text('3 / 5')
    page.evaluate('''window.tracked = {revision: 2, details: {
        title:'航标检修', current_objective:{text:'前往第二座航标'},
        objectives_completed:0, objectives_total:2}}''')
    expect(brief).to_contain_text('航标检修')
    expect(brief).to_contain_text('前往第二座航标')
    expect(progress).to_have_text('目标 0 / 2')
    expect(brief).to_contain_text('本地截止 —')
    page.evaluate('''() => {
      window.tracked.details.ends_at_unix_ms = 9000000000000000;
      window.tracked.details.title = '航标检修 · 截止异常';
    }''')
    expect(brief).to_contain_text('截止异常')
    expect(brief).to_contain_text('本地截止 —')
    # Two subsequent frame reads guarantee the first revision-only frame was consumed
    # before navigation can render the previously cached details.
    frame = page.evaluate('() => { window.tracked = {revision: 2}; return fixture.t; }')
    page.wait_for_function('(before) => fixture.t >= before + 2', arg=frame)
    page.click('[data-open=mission]')
    expect(page.locator('#contract')).to_contain_text('航标检修')
    expect(page.locator('main.mission')).to_contain_text('仅提供当前追踪任务')
    page.evaluate('window.tracked = null')
    expect(page.locator('#contract')).to_contain_text('未追踪任务')
    expect(page.locator('main.mission')).not_to_contain_text('航标检修')
    expect(page.locator('main.mission')).to_contain_text('全部已接任务')
    page.click('nav [data-view=flight]')
    expect(brief).not_to_contain_text('航标检修')
    expect(brief).to_contain_text('未追踪任务')
    page.evaluate('delete window.tracked')
    expect(brief).to_contain_text('低温医疗物资转运')
    assert 'trigger' not in page.evaluate('calls')


def customize_overview(page):
    page.set_viewport_size({'width': 1280, 'height': 720})
    page.click('nav [data-view=flight]')
    panel = page.locator('#overviewEditor')
    strip = page.locator('#switchStates > div')
    task = page.locator('#brief-mission')
    expect(strip).to_have_count(8)
    expect(page.locator('[data-custom=mission], #missionSlots, #resetMission')).to_have_count(0)
    tracked_mission(page)
    page.click('[data-custom=deck]')
    expect(panel).to_be_visible()
    expect(panel.locator('[data-action]')).to_have_count(0)
    page.select_option('#slot-deck-0', 'lights')
    expect(page.locator('#slot-deck-3')).to_have_value('gear')
    page.keyboard.press('Escape')
    expect(strip.first).to_contain_text('起落架')
    expect(task.locator('b').first).to_contain_text('低温医疗物资转运')
    page.click('[data-custom=deck]')
    for index in range(8):
        page.select_option(f'#slot-deck-{index}', '')
    expect(page.locator('#saveOverview')).to_be_disabled()
    page.click('#resetDeck')
    expect(page.locator('#saveOverview')).to_be_enabled()
    page.select_option('#slot-deck-0', 'engines')
    page.select_option('#slot-deck-1', 'noise')
    page.select_option('#slot-deck-7', '')
    for width, height in [(390, 844), (844, 390), (1280, 720)]:
        page.set_viewport_size({'width': width, 'height': height})
        assert panel.evaluate('el=>el.scrollWidth<=el.clientWidth && el.getBoundingClientRect().bottom<=innerHeight'), width
    page.click('#saveOverview')
    expect(panel).to_be_hidden()
    expect(strip).to_have_count(7)
    expect(strip.first).to_contain_text('引擎')
    expect(strip.nth(1)).to_contain_text('5')
    expect(task).to_contain_text('低温医疗物资转运')
    assert list(page.evaluate('JSON.parse(localStorage.getItem("vega.overview.v1"))')) == ['deck']
    select_frame(page, 'travel')
    expect(task).to_contain_text('医疗物资')
    select_frame(page, 'lost')
    expect(task).not_to_contain_text('医疗物资')
    expect(strip.first).to_contain_text('—')
    select_frame(page, 'normal')
    page.click('nav [data-view=mission]')
    expect(page.locator('#contract')).to_contain_text('医疗物资')
    page.click('nav [data-view=flight]')
    expect(strip.first).to_contain_text('引擎')
    assert 'trigger' not in page.evaluate('calls')
    # A valid 2.1.4 layout may have hidden every task field. Only the deck should survive.
    page.evaluate('''() => {
      const layout = JSON.parse(localStorage.getItem('vega.overview.v1'));
      layout.mission = ['safe', 'location', 'giver', 'destination'];
      localStorage.setItem('vega.overview.v1', JSON.stringify(layout));
    }''')
    page.reload(wait_until='networkidle')
    page.fill('#secret', 'test-only')
    page.click('#connect')
    expect(page.locator('#connectionDialog')).to_be_hidden()
    page.click('nav [data-view=flight]')
    expect(strip.first).to_contain_text('引擎')
    expect(strip).to_have_count(7)
    expect(task).to_contain_text('低温医疗物资转运')
    expect(task).to_contain_text('将剩余两箱')
    page.click('#settings')
    page.click('#customizeFlight')
    expect(panel.locator('select')).to_have_count(8)
    expect(page.locator('#slot-deck-0')).to_have_value('engines')
    page.click('#resetDeck')
    page.click('#saveOverview')
    expect(strip.first).to_contain_text('起落架')
    expect(strip).to_have_count(8)
    assert 'trigger' not in page.evaluate('calls')
    # Corrupt preferences cannot inject fields or duplicate status tiles.
    page.evaluate('''() => localStorage.setItem('vega.overview.v1', JSON.stringify({
      deck:['constructor','doors','lock','lights','cruise','coupled','night','gsafe'],
      mission:['progress','location','location','deadline']
    }))''')
    page.reload(wait_until='networkidle')
    page.click('#dismissLink')
    page.click('nav [data-view=flight]')
    expect(strip.first).to_contain_text('起落架')
    page.click('[data-custom=deck]')
    expect(page.locator('#slot-deck-0')).to_have_value('gear')
    page.click('#cancelOverview')
    page.click('#linkButton')
    page.fill('#secret', 'test-only')
    page.check('#armed')
    page.click('#connect')
    expect(page.locator('#connectionDialog')).to_be_hidden()
    expect(task).to_contain_text('医疗物资')


def live_action_browser(page):
    """Real list semantics: labels are not grants, and missing snapshots are not empty snapshots."""
    test_bridge(page)
    page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri())
    entries = [
        {'action_name': 'v_atc_request', 'category': 'comms'},
        {'action_name': 'v_invoke_ping', 'category': 'flight', 'holdable': True},
        {'action_name': 'v_eject', 'category': 'seat', 'holdable': True},
        {'action_name': 'v_self_destruct', 'category': 'seat'},
        {'action_name': 'v_emergency_exit', 'category': 'seat'},
        {'action_name': 'v_jettison_volatile_cargo', 'category': 'seat'},
        {'action_name': 'future_<b>key</b>', 'category': '<b>new</b>', 'holdable': True},
        *[{'action_name': f'next_action_{i}', 'category': 'flight'} for i in range(1, 13)],
        {'action_name': 'v_atc_request', 'category': 'duplicate'},
        {'action_name': ''},
    ]

    def snapshot(epoch, items, state='ready', access='ready'):
        page.evaluate('data => window.roster = data', {
            'epoch': epoch, 'actions': items, 'list_state': state,
            'action_state': access, 'armed': access == 'ready',
        })

    snapshot(2, entries, access='readonly')
    page.fill('#secret', 'test-only')
    page.click('#connect')
    expect(page.locator('main.flight')).to_be_visible()
    page.click('nav [data-view=deck]')
    keys = page.locator('#keys .key')
    field = page.locator('#deckSearch')
    expect(page.locator('#deckContext')).to_contain_text('19 项')
    expect(page.locator('#deckHint')).to_contain_text('只读')
    expect(keys).to_have_count(15)
    expect(page.locator('#keys [data-action]:enabled')).to_have_count(0)
    expect(page.locator('[data-action=v_lights]')).to_have_count(0)
    page.click('#nextKeys')
    expect(keys).to_have_count(4)
    page.click('#previousKeys')
    page.select_option('#deckCategory', 'comms')
    expect(keys).to_have_count(1)
    expect(keys.first).to_contain_text('呼叫塔台')
    page.select_option('#deckCategory', '')
    field.fill('next_action_12')
    expect(keys).to_have_count(1)
    expect(keys.first).to_contain_text('next_action_12')
    field.fill('')
    assert 'trigger' not in page.evaluate('calls')
    snapshot(3, entries)
    expect(page.locator('[data-action=v_atc_request]')).to_be_enabled()
    expect(page.locator('#keys [data-protected=true] button:disabled')).to_have_count(4)
    expect(page.locator('#keys [data-protected=true] [data-hold]')).to_have_count(0)
    field.fill('future')
    expect(keys.first.locator('b')).to_have_text('future_<b>key</b>')
    expect(keys.first.locator('b b')).to_have_count(0)
    page.click('#keys [data-hold]')
    expect(page.locator('#actionReview')).to_be_visible()
    expect(page.locator('#reviewDetail')).to_contain_text('保持 0.8 秒')
    page.keyboard.press('Escape')
    page.click('#keys [data-hold]')
    snapshot(4, [entries[0]])
    expect(page.locator('#actionReview')).to_be_hidden()
    expect(keys).to_have_count(0)
    assert 'trigger' not in page.evaluate('calls')
    field.fill('呼叫')
    page.click('[data-action=v_atc_request]')
    assert page.evaluate('sent') == [{'name': 'v_atc_request', 'hold': 0, 'epoch': 4}]
    snapshot(5, [entries[6]])
    field.fill('future')
    page.click('#keys [data-hold]')
    page.click('#approveAction')
    assert page.evaluate('sent[1]') == {'name': 'future_<b>key</b>', 'hold': 800, 'epoch': 5}
    snapshot(6, [], state='empty', access='empty')
    expect(keys).to_have_count(0)
    expect(page.locator('#deckHint')).to_contain_text('空清单')
    snapshot(7, [], state='failed', access='failed')
    expect(page.locator('#deckHint')).to_contain_text('读取失败')
    assert page.evaluate('sent.length') == 2
    page.close()


def exercise(page):
    errors = []
    page.on('pageerror', lambda exc: errors.append(str(exc)))
    test_bridge(page)
    page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri())
    page.wait_for_load_state('networkidle')
    expect(page.locator('#connectionDialog')).to_be_visible()
    expect(page.locator('#source')).to_have_text('未连接游戏')
    expect(page.locator('#scene, #offline, #mk2Toggle')).to_have_count(0)
    assert page.evaluate('calls') == ['source']  # Native startup lookup only, no game or frames.
    page.fill('#secret', 'test-only')
    page.check('#armed')
    page.click('#connect')
    expect(page.locator('#connectionDialog')).to_be_hidden()
    buttons = page.locator('nav button[data-view]')
    expect(buttons).to_have_count(9)
    expect(page.locator('#bearing')).to_contain_text('°', timeout=1500)
    exercise_overview(page)
    customize_overview(page)
    # Hold each scene until the pinned display observes recovery without a respawn.
    page.click('nav [data-view=flight]')
    select_frame(page, 'down')
    expect(page.locator('#alert')).to_contain_text('角色失去行动能力')
    expect(page.locator('#openWrist, #wrist, [aria-keyshortcuts="M"]')).to_have_count(0)
    select_frame(page, 'away')
    expect(page.locator('#alert')).to_be_hidden()
    expect(page.locator('main.flight')).to_be_visible()
    expect(page.locator('#identity')).to_contain_text('步行')
    assert 'trigger' not in page.evaluate('calls')
    page.click('#follow')
    expect(page.locator('main.life')).to_be_visible()
    select_frame(page, 'landing')
    expect(page.locator('#approach')).to_be_visible(timeout=1500)
    expect(page.locator('#approach')).to_contain_text('雷达高度')
    page.click('#projectionToggle')
    expect(page.locator('#faces .face').first).to_be_visible()
    expect(page.locator('#approach')).to_be_hidden()
    page.click('#projectionToggle')
    expect(page.locator('#approach')).to_be_visible()
    select_frame(page, 'lost')
    expect(page.locator('#approach')).not_to_be_visible()
    select_frame(page, 'normal')
    page.click('nav [data-view=engineering]')
    expect(page.locator('#supply [data-system]')).to_have_count(9)
    expect(page.locator('#busMap [data-node]')).to_have_count(9)
    assert page.evaluate('''() => {
        const controls = [...document.querySelectorAll('#supply [data-system]')];
        return controls.every(button => {
            const pin = document.querySelector(`#busMap [data-node="${button.dataset.system}"] text`);
            return pin && pin.textContent === button.querySelector('.index').textContent;
        });
    }''')
    select_frame(page, 'outage')
    page.click('[data-system=weapons]')
    expect(page.locator('#systemDetail')).to_contain_text('未供电')
    expect(page.locator('#busMap [data-node=weapons]')).to_have_attribute('data-state', 'off')
    expect(page.locator('[data-system=weapons]')).to_have_attribute('aria-pressed', 'true')
    select_frame(page, 'lost')
    expect(page.locator('#busMap [data-node=weapons]')).to_have_attribute('data-state', 'unknown')
    expect(page.locator('#systemDetail')).not_to_contain_text('未供电')
    expect(page.locator('#identity')).not_to_contain_text('VEGA-01')
    select_frame(page, 'normal')
    for width, height in [(1440, 900), (390, 844), (844, 390), (768, 1024), (1280, 720)]:
        page.set_viewport_size({'width': width, 'height': height})
        page.click('nav [data-view=mission]')
        expect(page.locator('#location')).to_contain_text('新巴贝奇')
        for button in buttons.all():
            button.click()
            view = button.get_attribute('data-view')
            expect(button).to_have_attribute('aria-current', 'page')
            expect(page.locator(f'main.{view} {PANELS[view]}')).to_be_visible()
            assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), (width, view)
            if width >= 1280 and view == 'flight':
                assert page.evaluate('document.querySelector("nav").getBoundingClientRect().bottom <= innerHeight')
    page.keyboard.press('m')
    expect(page.locator('dialog[open]')).to_have_count(0)
    expect(page.locator('main.log')).to_be_visible()
    page.click('#follow')
    for scene, view in [('alert', 'combat'), ('travel', 'quantum'), ('away', 'life'),
                        ('lost', 'perf'), ('normal', 'flight')]:
        select_frame(page, scene)
        expect(page.locator('nav [aria-current]')).to_have_attribute('data-view', view)
        expect(page.locator(f'main.{view} {PANELS[view]}')).to_be_visible()
    for scene, count in [('bubble', 1), ('dual', 2), ('normal', 4)]:
        select_frame(page, scene)
        expect(page.locator('#faces .face')).to_have_count(count)
    page.click('nav [data-view=deck]')
    expect(page.locator('#keys button[data-action] > svg.glyph')).to_have_count(3)
    expect(page.locator('[data-action=v_toggle_landing_system] small')).to_have_text('收起')
    page.click('#edit')
    page.click('[data-action=v_lights]')
    expect(page.locator('#keys .picked')).to_have_attribute('data-action', 'v_lights')
    page.click('[data-action=v_toggle_landing_system]')
    page.click('#edit')
    expect(page.locator('#keys button').first).to_have_attribute('data-action', 'v_lights')
    select_frame(page, 'dual')
    expect(page.locator('#keys button').first).to_have_attribute('data-action', 'v_toggle_landing_system')
    select_frame(page, 'alert')
    expect(page.locator('main.deck')).to_be_visible()
    expect(page.locator('#alert')).to_contain_text('导弹来袭')
    expect(page.locator('#keys [data-action]')).to_have_count(3)
    assert page.evaluate('calls.filter(k=>k==="trigger").length') == 0
    page.click('[data-action=v_lights]')
    expect(page.locator('#toast')).to_contain_text('已受理')
    select_frame(page, 'lost')
    expect(page.locator('[data-action]')).to_have_count(0)
    page.keyboard.press('9')
    expect(page.locator('#events')).to_contain_text('已受理')
    page.click('#freeze')
    page.locator('#cursor').press('Home')
    expect(page.locator('#cursor')).to_have_value('0')
    expect(page.locator('#point')).to_contain_text('雷达高度')
    page.click('#linkButton')
    page.click('#disconnect')
    expect(page.locator('#source')).to_have_text('未连接游戏')
    page.click('nav [data-view=log]')
    expect(page.locator('#point')).to_have_text('暂无采样')
    assert page.evaluate('''async () => {
      const count=() => calls.filter(k=>k==='frames').length;
      const n=count(); await new Promise(r=>setTimeout(r,1100));
      return count()===n && calls.filter(k=>k==='trigger').length===1;
    }''')
    assert not errors, errors


if __name__ == '__main__':
    with sync_playwright() as pw:
        browser = pw.chromium.launch(headless=True)
        try:
            page = browser.new_page()
            test_bridge(page)
            page.goto(Path(__file__).with_name('web').joinpath('index.html').as_uri())
            page.fill('#secret', 'test-only')
            page.click('#connect')
            expect(page.locator('#source')).to_have_text('游戏已连接')
            page.evaluate('vegaBackground(true)')
            page.wait_for_timeout(250)  # allow one already outstanding read to settle
            reads = page.evaluate('calls.length')
            page.wait_for_timeout(350)
            assert page.evaluate('calls.length') == reads
            page.evaluate('vegaBackground(false); vegaBackground(false); vegaBackground(false)')
            page.wait_for_function('(n) => calls.length > n + 2', arg=reads)
            assert page.evaluate('calls.filter(c=>c==="source").length') == 2  # startup + manual
            page.evaluate('window.delayReads = true')
            page.wait_for_function('() => !!window.releaseRead')
            page.click('#settings')
            page.check('#record')
            expect(page.locator('#record')).to_be_enabled()
            page.evaluate('releaseRead(false)')  # response predates the record command
            page.wait_for_function('() => !!window.releaseRead')
            assert page.is_checked('#record')
            page.evaluate('vegaBackground(true); vegaBackground(false); releaseRead(true)')
            page.wait_for_function('() => !!window.releaseRead')
            assert page.locator('#source').text_content() == '游戏已连接'
            page.evaluate('window.delayReads = false; releaseRead(false)')
            assert page.evaluate('window.maxReads') == 1
            page.close()
            live_action_browser(browser.new_page())
            station_layout(browser.new_page())
            cockpit_readouts(browser.new_page())
            life_readouts(browser.new_page())
            remembered_link(browser.new_page())
            exercise(browser.new_page())
            shield_switch(browser.new_page())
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
