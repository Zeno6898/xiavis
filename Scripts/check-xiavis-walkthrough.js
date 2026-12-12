// Usage: node Scripts/check-xiavis-walkthrough.js
// Exercise the preview's own script via its delegated DOM events. No browser, network or iOS build.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const file = path.join(__dirname, '../Docs/xiavis-walkthrough.html');
const html = fs.readFileSync(file, 'utf8');
const script = html.match(/<script>([\s\S]+?)<\/script>/)[1];
assert.match(html, /default-src 'none'/);
assert.doesNotMatch(script, /\b(fetch|XMLHttpRequest|WebSocket|getUserMedia|localStorage|sessionStorage|geolocation)\b/);

const listeners = {}, nodes = new Map();
function node(id) {
    const children = new Set();
    const element = {
        id, scrollTop: 0, scrollHeight: 1000, focus() {},
        get innerHTML() { return this.html || ''; },
        set innerHTML(text) {
            for (const child of children) nodes.delete(child);
            children.clear();
            this.html = text;
            for (const [, child] of text.matchAll(/ id="([a-zA-Z]+)"/g)) {
                children.add(child);
                node(child);
            }
        }
    };
    nodes.set(id, element);
}
for (const id of ['phoneMode', 'appearance', 'caseTitle', 'cases', 'guide', 'intro', 'clockTime', 'nav', 'screen', 'bottom', 'toast']) node(id);
function byID(id) {
    assert.ok(nodes.has(id), 'Missing visible element #' + id);
    return nodes.get(id);
}
const classes = new Set();
const document = {
    documentElement: { classList: {
        contains: name => classes.has(name),
        toggle(name, on) { if (on) classes.add(name); else classes.delete(name); }
    } },
    getElementById: byID,
    addEventListener(name, handler) { listeners[name] = handler; }
};
const timers = new Map();
let timerID = 0;
const clock = {
    setTimeout(callback, delay) {
        const id = ++timerID;
        timers.set(id, {callback, delay});
        return id;
    },
    clearTimeout(id) { timers.delete(id); }
};
function tick() {
    const next = [...timers.entries()].find(([, timer]) => timer.delay === 6500);
    assert.ok(next, 'No pending scene');
    timers.delete(next[0]);
    next[1].callback();
}
function stopped() {
    assert.ok(![...timers.values()].some(t => t.delay === 6500), 'Playback still active');
}
vm.runInNewContext(script, { document, window: { matchMedia: () => ({ matches: false }) }, ...clock }, { filename: file, timeout: 2000 });
const staticButtons = html.split('<script>')[0].match(/<button [^>]+>/g);
const markup = () => [...staticButtons, ...[...nodes.values()].map(e => e.innerHTML)].join('\n');
function click(action) {
    const tag = markup().match(new RegExp('<button [^>]*data-do="' + action + '"[^>]*>'))?.[0];
    assert.ok(tag && !tag.includes('disabled'), 'Missing or disabled action ' + action);
    const button = {dataset: {do: action}};
    listeners.click({target: {closest() { return button; }}});
}
function input(id, value, type = 'input') {
    const target = byID(id);
    target.value = value;
    listeners[type]({target});
}
function enter(id, isComposing = false) {
    listeners.keydown({target: byID(id), key: 'Enter', isComposing, preventDefault() {}});
}
function shows(...values) {
    for (const value of values) assert.ok(markup().includes(value), 'Not displayed: ' + value);
}
function hides(...values) {
    for (const value of values) assert.ok(!markup().includes(value), 'Should be hidden: ' + value);
}
function screenHas(...values) {
    for (const value of values) assert.ok(byID('screen').innerHTML.includes(value), 'Missing from device: ' + value);
}
function countTrips(n) {
    assert.equal((byID('screen').innerHTML.match(/data-do="trip:\d+"/g) || []).length, n);
}
function test(label, run) {
    run();
    console.log('✓ ' + label);
}

test('默认打开我的一天，区分自己要做、等待对方和方向不明', () => {
    shows('我的一天', '09:05', '早上的两条约定');
    screenHas('今天 1 件','等进展 1 件','给小禾发星澜项目报价','到达办公室时','等 An 发报价','待确认','与小林核对报价发送安排');
    click('follow:quote'); screenHas('办公室','查看原文'); click('history');
    screenHas('我：回办公室把星澜项目报价发给你','Zalo · 小禾 · 页面');
    click('back'); click('back'); click('chat'); click('moreQueries'); click('ask:5'); screenHas('等 An 发报价');
    click('follow:minh'); click('history'); screenHas('Hôm nay 12:00 tôi sẽ gửi báo giá cho bạn');
    click('back'); click('back'); click('back'); click('voice'); click('say:6'); screenHas('给小禾发星澜项目报价');
});

test('取件和取餐在同一个答案里，取餐码只在对应原文出现', () => {
    click('case:4'); click('advance');
    screenHas('取餐 · 中心广场店','取快递 · 海景花园驿站','给小禾发星澜项目报价');
    hides('A18','SF123456789','LK20261212001');
    click('voice'); click('say:7'); screenHas('取餐 · 中心广场店','取快递 · 海景花园驿站');
    click('follow:coffee'); hides('A18'); click('history'); screenHas('取餐码 A18','订单号 LK20261212001');
    click('back'); click('back'); click('back'); click('advance');
    click('chat'); input('message','还有什么没取？'); enter('message');
    screenHas('取快递 · 海景花园驿站'); hides('中心广场店','A18');
});

test('同一件事变更后只更新一次，改约后解除冲突，完成和取消自动折叠', () => {
    click('case:4'); click('advance'); click('advance');
    screenHas('今天 3 件','时间重叠','14:30','按时赴约 · 中心服务站');
    assert.equal(byID('screen').innerHTML.match(/data-do="follow:quote"/g).length, 1);
    click('collision'); screenHas('给小禾发星澜项目报价','按时赴约 · 中心服务站');
    click('follow:quote'); click('history');
    screenHas('星澜项目报价截止时间改到今天 14:30','我：回办公室把星澜项目报价发给你');
    click('back'); click('back'); click('back');
    click('advance'); screenHas('16:00','14:30','已完成'); hides('时间重叠','取快递 · 海景花园驿站');
    click('follow:service'); click('history'); screenHas('预约已改期','预约成功','16:00','14:30');
    click('back'); click('back'); click('advance');
    screenHas('今天 0 件','等进展 0 件','办理入住 · 河内湖畔酒店','周五前把样板颜色定下来','已完成');
    hides('data-do="follow:quote"','data-do="follow:minh"','data-do="follow:service"');
    click('expandDone'); screenHas('已自动完成','已取消 1','已完成 4');
    hides('data-do="follow:service"');
    click('expandCancelled'); screenHas('data-do="follow:service"');
    click('expandCancelled'); hides('data-do="follow:service"');
    click('follow:quote'); click('history');
    screenHas('我：星澜项目报价已发给你','截止时间改到','回办公室');
    click('back'); click('back'); click('follow:minh'); click('history'); screenHas('Tôi đã gửi báo giá cho bạn');
    click('back'); click('mark:minh'); screenHas('等进展 1 件','等 An 发报价');
});

test('纠正误判可撤销，隐藏后新记录不会让它复活', () => {
    click('case:4'); click('follow:review'); click('dismissFollow'); hides('与小林核对报价发送安排');
    click('restore:review:auto'); screenHas('与小林核对报价发送安排');
    click('follow:review'); click('acceptFollow'); screenHas('今天 2 件');
    click('restore:review:auto'); screenHas('今天 1 件','待确认');
    click('follow:quote'); click('dismissFollow'); click('advance'); click('advance');
    hides('给小禾发星澜项目报价','时间重叠');
    click('advance'); click('advance'); click('expandDone');
    hides('data-do="follow:quote"');
});

test('读屏、通知分开授权，关闭来源后先前的查询也不显示隐藏记录', () => {
    click('case:4'); click('advance'); click('chat'); click('moreQueries'); click('ask:7'); screenHas('取餐 · 中心广场店'); click('back');
    click('menu'); click('sense'); click('apps'); click('info:9'); click('perm:0'); click('back');
    click('master'); click('back'); click('back');
    screenHas('取快递 · 海景花园驿站','等 An 发报价');
    hides('取餐 · 中心广场店','给小禾发星澜项目报价');
    click('chat'); hides('取餐 · 中心广场店'); click('back');
    click('summary'); hides('取餐 · 中心广场店','给小禾发星澜项目报价');
    click('origin:parcel'); screenHas('您的快递已到站');
});

test('对方到了约定时间未见结果才提示，后续消息会收起提示', () => {
    click('case:4'); click('advance'); click('advance'); hides('可以跟进 · 等 An 发报价');
    click('advance'); screenHas('可以跟进 · 等 An 发报价','已保存的记录里还没看到结果');
    click('advance'); hides('可以跟进 · 等 An 发报价');
});
test('说话人不明时可以直接选等对方，不把事情记在自己头上', () => {
    click('case:4'); click('follow:review'); click('awaitFollow');
    screenHas('今天 1 件','等进展 2 件','等小林发报价');
    click('restore:review:auto'); screenHas('今天 1 件','等进展 1 件','与小林核对报价发送安排');
});
test('自动播放不要求录入，点开详情或切换场景就暂停', () => {
    click('case:4'); click('play'); tick(); shows('10:08'); click('follow:coffee'); stopped();
    click('back'); click('play'); tick(); tick(); tick(); stopped();
    shows('14:12'); screenHas('办理入住 · 河内湖畔酒店');
    click('play'); tick(); click('case:1'); stopped(); shows('选择 App');
});

test('首次选择仅开启读屏，聊天来源不自动获得购票权限', () => {
    click('case:0');
    screenHas('微信','Zalo','铁路12306','携程旅行');
    assert.match(byID('bottom').innerHTML, /data-do="voice".*primary voice.*data-do="chat".*data-do="add"/);
    click('quick');
    click('view:0');
    screenHas('未读取本页');
    click('home');
    countTrips(0);
    click('menu');
    click('sense');
    click('apps');
    shows('已选 2 个 App');
    click('travelApps');
    shows('已选 4 个 App');
    click('info:2');
    assert.equal((byID('screen').innerHTML.match(/aria-checked="false"/g) || []).length, 3);
    click('perm:0');
    shows('aria-checked="true"');
});

test('高铁自动入列，重复查看不重复，来源与票面一致', () => {
    click('case:0');
    click('bundle');
    click('view:0');
    screenHas('铁路12306 已出票','已自动整理');
    click('view:0');
    screenHas('没有重复添加');
    click('home');
    countTrips(1);
    screenHas('广州南站','深圳北站','18:25','19:05','检票口 8B','座位 12A');
    click('trip:0');
    click('source');
    screenHas('06车12A号','G1234');
    click('back');
    click('back');
    countTrips(1);
});

test('中越航班保留两地时间，退票只撤下同一张票', () => {
    click('view:1');
    click('home');
    countTrips(2);
    screenHas('越南当地时间','北京时间','航站楼 T2','登机口 B12');
    click('trip:0');
    click('refund:0');
    screenHas('退票成功','已从「待出行」撤下');
    click('home');
    countTrips(1);
    screenHas('VN123');
    hides('data-do="trip:0"');
    click('menu');
    click('places');
    click('tickets');
    shows('已添加 · 查看行程');
    hides('从近期票据添加行程');
    click('rescan');
    click('trip:1');
    click('tripEdit');
    input('departure','16:10','change');
    click('saveTrip');
    screenHas('16:10','未设置');
    click('tripEdit');
    click('station');
    click('confirmStation');
    click('saveTrip');
    click('refund:1');
    screenHas('已手动调整');
});

test('暂停或撤回读屏后隐藏行程，开关恢复后可见', () => {
    click('case:3');
    click('view:1');
    click('home');
    countTrips(2);
    click('menu'); click('sense'); click('apps'); click('toggle:2'); click('back'); click('back');
    countTrips(1);
    click('menu'); click('sense'); click('apps'); click('master'); click('back'); click('back');
    countTrips(0);
    click('voice'); click('say:2'); screenHas('暂无待出行的行程');
    click('back'); click('apps'); click('master'); click('back');
    countTrips(1);
    click('chat'); input('message','我几点出发？'); enter('message');
    screenHas('12月14日 15:30 · 北京时间','航班 VN123','广州白云机场 → 河内内排机场','登机口 B12');
});

test('语音与对话查同一行程，共享待办并避免重复执行', () => {
    click('case:3'); click('home'); hides('今天暂无待办'); click('voice');
    screenHas('语音模拟','不会打开麦克风');
    click('say:2'); screenHas('有 1 趟行程待出发','12月13日 18:25 · 北京时间','高铁 G1234','广州南站 → 深圳北站','检票口 8B');
    click('trip:0'); screenHas('G1234');
    click('back'); click('voiceAgain'); click('say:0'); screenHas('已记入待办');
    click('task:0'); screenHas('交报价','明天上午九点');
    click('back'); click('back'); click('chat'); click('ask:2'); screenHas('有 1 趟行程待出发','12月13日 18:25 · 北京时间','高铁 G1234');
    input('message','提醒我明天上午九点交报价'); enter('message'); screenHas('已在待办中');
    input('message','今晚吃饭吗？'); click('send'); screenHas('这句话没有保存');
    input('message','添加待办：今晚给小禾打电话'); click('send'); screenHas('已记入待办');
    input('message','今天有哪些待办？'); enter('message'); screenHas('今天还有 1 件待办');
    click('back'); screenHas('明天上午九点','给小禾打电话');
});

test('本机短语音直接记录明确安排，保留今晚且不重复添加', () => {
    click('case:0'); click('voice'); click('say:4'); screenHas('已记入待办');
    click('voiceAgain'); click('say:4'); screenHas('已在待办中');
    click('back'); screenHas('今晚','和小禾吃饭');
});

test('语音草稿没有自动添加或发送，转对话后仍可编辑', () => {
    click('case:0'); click('voice'); click('say:3');
    screenHas('尚未保存'); click('transfer');
    shows('value="跟小禾确认餐厅"');
    hides('class="message me"');
    input('message','提醒我今晚跟小禾确认餐厅'); enter('message');
    screenHas('已记入待办');
    click('back'); click('voice'); click('type'); input('draft','带雨伞');
    shows('记为待办'); click('process'); screenHas('已记入待办');
    click('back'); screenHas('带雨伞','跟小禾确认餐厅');
});

test('输入法选词不提前提交，回车添加一行，转义文字，可编辑、撤销', () => {
    click('case:0'); click('add');
    input('title','明天 14:00 <开会>'); enter('title',true); shows('添加待办');
    enter('title'); screenHas('明天 14:00','&lt;开会&gt;'); hides('<开会>');
    click('task:0'); click('edit'); click('moreDetails'); input('place','青屿酒家'); input('memo','订位');
    click('save'); screenHas('青屿酒家','订位');
    click('done:0'); screenHas('已完成'); click('undo:0'); screenHas('青屿酒家'); click('back');
    click('add'); click('dictate'); click('save'); screenHas('开会');
});

test('邀约能查看原文，今晚不自动指定钟点，来源可撤回', () => {
    click('case:2'); click('raw'); screenHas('今晚一起吃饭好吗？'); click('back');
    click('confirm'); click('task:0'); screenHas('今晚','青屿酒家','核对原文');
    click('back'); click('summary'); click('filter:2'); click('raw'); screenHas('青屿酒家');
    click('back'); click('back'); click('menu'); click('sense'); click('apps');
    click('toggle:1'); click('back'); click('back'); click('summary');
    hides('青屿酒家');
});

test('保留批量选择与系统来源收起功能，银行不会被批量选中', () => {
    click('case:1'); hides('备忘录'); click('expand'); shows('备忘录');
    input('search','携程'); shows('data-do="toggle:3"'); hides('data-do="toggle:2"');
    input('search',''); click('batch'); click('all'); click('check'); hides('示例银行');
    click('join'); screenHas('已选 5 个 App'); click('reset'); screenHas('已选 2 个 App');
});

test('首页和详情共用状态图形，完成操作与状态图形分开', () => {
    click('case:4');
    screenHas('status-mark waiting','status-mark review','g-waiting','g-review','data-do="mark:minh"');
    hides('class="badge','>等</span>','>?</span>','data-do="mark:review"');
    click('follow:minh'); screenHas('status-mark waiting','g-waiting');
    click('back'); click('follow:review'); screenHas('status-mark review','g-review');
    shows('class="soft secondary-action"');
    click('back'); click('case:2'); screenHas('status-mark review','g-review');
});

test('直接改成等对方，完成后重新打开仍按等进展处理', () => {
    click('case:4'); click('waitFor:review');
    screenHas('等进展 2 件','等小林发报价');
    click('mark:review'); screenHas('等进展 1 件');
    click('expandDone'); screenHas('等小林发报价');
    click('mark:review'); screenHas('等进展 2 件','等小林发报价');
    hides('与小林核对报价发送安排','status-mark review');
});

test('切换外观不改变待办、来源、播放位置或返回路径', () => {
    click('case:4'); click('approve:review'); click('follow:review');
    shows('g-moon'); click('appearance');
    assert.ok(classes.has('dark')); shows('g-sun');
    screenHas('给小林发报价','微信 · 小林');
    click('back'); screenHas('给小林发报价','等进展 1 件');
    click('appearance'); assert.ok(!classes.has('dark')); shows('g-moon');
    click('case:4'); click('play'); tick(); click('appearance'); tick();
    shows('模拟 · 3 / 5'); click('appearance'); click('case:4'); stopped();
});

test('首页可直接忽略、撤销、完成首项并恢复', () => {
    click('case:4'); click('reject:review'); hides('status-mark review');
    click('restore:review:auto'); screenHas('status-mark review');
    click('mark:quote'); screenHas('今天 0 件');
    click('restore:quote:auto'); screenHas('今天 1 件','接下来 · 到达办公室时');
});

test('两种外观的状态图标和辅助文字有足够对比度', () => {
    function luminance(hex) {
        const digits = hex.length === 3 ? [...hex].map(x => x + x).join('') : hex;
        const [r,g,b] = digits.match(/../g).map(part => {
            const v = parseInt(part,16) / 255;
            return v <= .04045 ? v/12.92 : ((v+.055)/1.055)**2.4;
        });
        return .2126*r + .7152*g + .0722*b;
    }
    for (const theme of [':root{',':root.dark{']) {
        const palette = html.split(theme)[1].split('}')[0];
        const colors = Object.fromEntries([...palette.matchAll(/--([a-z]+):#([a-f0-9]+)/gi)].map(m => [m[1],m[2]]));
        for (const [fg,bg] of [['green','tide'],['amber','sand'],['light','paper'],['light','bg'],['blue','paper']]) {
            const [low,high] = [luminance(colors[fg]),luminance(colors[bg])].sort((a,b) => a-b);
            assert.ok((high+.05)/(low+.05) >= 4.5, theme+' '+fg+' on '+bg);
        }
    }
});

test('六项本机查询共用即时结果卡，未到约定时间不催促', () => {
    click('case:4'); click('chat');
    screenHas('今日待办','下趟行程','更多本机查询');
    hides('data-do="ask:8"');
    click('moreQueries'); screenHas('我答应过什么','时间有冲突吗','有什么要跟进');
    click('ask:8'); screenHas('还有 1 件答应过的事','给小禾发星澜项目报价');
    click('moreQueries'); click('ask:9'); screenHas('暂无已到约定时间的跟进'); hides('给小禾发星澜项目报价');
    click('dismissLocal'); hides('暂无已到约定时间的跟进');
    click('back'); click('advance'); click('advance'); click('chat');
    click('moreQueries'); click('ask:10'); screenHas('这两件事相隔不到半小时','中心服务站','给小禾发星澜项目报价');
    click('back'); click('advance'); click('voice'); click('say:9'); screenHas('暂未看到结果','等 An 发报价');
    click('voiceAgain'); click('say:10'); screenHas('今明两天没发现时间靠近的待办');
});

test('本机结果能展开、收起和编辑，快捷查询保留输入框的草稿', () => {
    click('case:4'); click('advance'); click('chat');
    input('message','保留这份草稿'); click('moreQueries'); click('ask:6');
    screenHas('看全部','取餐 · 中心广场店'); shows('value="保留这份草稿"');
    click('showMatches'); screenHas('取快递 · 海景花园驿站','给小禾发星澜项目报价');
    click('showMatches'); hides('取快递 · 海景花园驿站');
    input('message','提醒我明天开会'); click('send'); screenHas('已记入待办','未设定时提醒');
    click('localEdit:0'); input('title','提交文件'); click('save'); screenHas('提交文件');
    click('ask:1'); screenHas('今天还有 3 件待办'); hides('提交文件');
});

test('语音拒绝、重试和没听清时可保留原稿转文字，不会自动写入', () => {
    click('case:0'); click('voice'); screenHas('正在听','说完了','改用文字');
    click('voiceStop'); screenHas('没听清'); input('draft','明天上午九点交报价'); shows('按文字处理');
    click('voiceAgain'); click('voiceDenied'); screenHas('直接打字','打开系统设置','明天上午九点交报价');
    click('voiceSettings'); shows('离线预览不会打开系统设置');
    click('voiceAgain'); click('voiceStop'); screenHas('已保留文字','明天上午九点交报价');
    click('process'); screenHas('已记入待办','明天上午九点','交报价');
    click('dismissLocal'); input('draft','今天先做什么？'); click('process');
    screenHas('今天暂无要处理的待办'); hides('已记入待办');
});

test('时间片段、疑问和转述不会自动入库，普通对话需明确要求添加', () => {
    click('case:0'); click('chat');
    input('message','提醒我明天'); click('send'); screenHas('修改原话'); hides('已记入待办');
    click('correctLocal'); shows('value="提醒我明天"');
    for (const line of ['今晚和小禾吃饭','今晚一起吃饭吗？','他说要提醒我明天开会']) {
        input('message',line); click('send'); screenHas('这句话没有保存');
    }
    click('ask:1'); screenHas('今天暂无待办');
    click('back'); click('voice'); click('type');
    for (const text of ['今晚不和小禾吃饭','今晚和小禾吃饭？','明天他说要开会']) {
        input('draft',text); shows('记为待办'); hides('按文字处理');
    }
    input('draft','明天14:00开会'); shows('按文字处理'); click('process'); screenHas('已记入待办');
});

test('只看手机收起演示面板，保留当前页面，并暂停播放', () => {
    click('case:4'); click('play'); click('phoneMode'); stopped();
    assert.ok(classes.has('phone')); screenHas('status-mark waiting');
    click('follow:minh'); click('phoneMode'); assert.ok(!classes.has('phone'));
    screenHas('等 An 发报价'); click('back');
});

test('首次授权和连接分开，暂停可查设置，撤销忽略邀约后可查看原文', () => {
    click('case:0'); click('quick'); screenHas('等待本地连接');
    click('connectInfo'); screenHas('离线预览不会连接'); click('back');
    click('menu'); click('sense'); click('apps'); click('master'); click('back'); click('back');
    screenHas('读屏已暂停');
    click('case:2'); click('ignore'); hides('status-mark review'); click('restoreInvite');
    click('review'); click('raw'); screenHas('今晚一起吃饭好吗？'); click('back');
    click('save'); screenHas('class="picked"','今晚','和小禾吃饭');
});

test('未改动的行程继续自动跟踪退票，更晚的出发时间不会配上更早的抵达时间', () => {
    click('case:3'); click('home'); click('trip:0'); click('tripEdit'); shows('完成');
    click('saveTrip'); screenHas('已出票'); hides('已调整');
    click('refund:0'); screenHas('已从「待出行」撤下');
    click('case:3'); click('home'); click('trip:0'); click('tripEdit');
    input('departure','20:18','change'); shows('保存行程');
    click('saveTrip'); screenHas('已调整','20:18','待核对'); hides('19:05');
});

test('手动补记在标题栏保存，同一句仅加一次，指定日期后不挤占今日', () => {
    click('case:0'); click('dismiss'); click('add');
    assert.match(byID('nav').innerHTML, /data-do="save"[^>]*disabled/);
    input('title','今晚核对清单'); shows('已识别 · 今晚'); click('save');
    screenHas('class="picked"','核对清单');
    click('add'); input('title','今晚核对清单'); click('save'); shows('已在待办中');
    assert.equal((byID('screen').innerHTML.match(/data-do="task:0"/g)||[]).length,1); hides('data-do="task:1"');
    click('add'); input('title','交底'); input('when','仅选日期','change'); input('date','2026-12-15');
    click('save'); screenHas('之后','2026-12-15','交底');
    click('add'); input('title','出门'); input('when','具体时间','change'); input('clock','07:15');
    click('save'); shows('请选择未来的提醒时间'); input('date','2026-12-13'); click('save'); screenHas('明天 07:15','出门');
});

test('预览中的品牌图、两套配色和状态图标尺寸与手机源码一致', () => {
    const app = path.join(__dirname, '../Xiavis/native/ios-app/Poki');
    const style = fs.readFileSync(path.join(app,'XiaToday/XiaStyle.swift'),'utf8');
    const icon = fs.readFileSync(path.join(app,'BrandArt/XiaIcon.png'));
    assert.ok(html.includes('data:image/png;base64,'+icon.toString('base64')));
    const names = {bg:'canvas', paper:'paper', ink:'ink',light:'secondary',blue:'accent',
                   navy:'navy',cloud:'mist',green:'waiting',amber:'review'};
    for (const [index,theme] of [':root{',':root.dark{'].entries()) {
        const palette = html.split(theme)[1].split('}')[0];
        const colors = Object.fromEntries([...palette.matchAll(/--([a-z]+):#([a-f0-9]+)/gi)].map(m => [m[1],m[2]]));
        for (const [css,swift] of Object.entries(names)) {
            const definition = style.split('static let '+swift+' = Color(')[1].split(')')[0];
            const native = [...definition.matchAll(/0x([A-Fa-f0-9]{6})/g)][index][1].toLowerCase();
            const web = colors[css].length === 3 ? [...colors[css]].map(x => x+x).join('') : colors[css];
            assert.equal(native,web,theme+' '+swift);
        }
        const stops = style.split('struct XiaFocusSurface: View')[1].split('startPoint:')[0];
        const picked = html.split(index ? ':root.dark .picked{' : '.picked{')[1].split('}')[0];
        const native = [...stops.matchAll(/0x([a-f0-9]{6})/gi)].filter((_,i)=>i%2===index).map(m=>m[1].toLowerCase());
        assert.deepEqual([...picked.matchAll(/#([a-f0-9]{6})\b/gi)].map(m=>m[1]),native);
    }
    const tile = style.split('struct XiaStatusGlyph: View')[1].split('struct XiaFocusSurface')[0];
    const [width,height] = tile.match(/\.frame\(width: (\d+), height: (\d+)\)/).slice(1);
    const radius = tile.match(/RoundedRectangle\(cornerRadius: (\d+)/)[1];
    const web = html.split('.status-mark,.icon{')[1].split('}')[0];
    assert.ok(web.includes('width:'+width+'px') && web.includes('height:'+height+'px') &&
              web.includes('border-radius:'+radius+'px'));
});


test('更多中的控机入口只打开独立 App，返回今天，设置里区分在线和授权', () => {
    click('case:4'); click('menu'); click('openCompanion');
    shows('不传递聊天或录音'); click('menu'); click('settings'); click('agentInfo');
    screenHas('中继与授权','回调地址'); click('back'); click('connectInfo');
    screenHas('读屏、回环与配对','后台运行与断线恢复'); click('back');
    click('dictationInfo'); screenHas('听写只填草稿'); click('back'); click('back');
    click('voice'); click('voiceModelInfo'); screenHas('通话结束后','最近一问一答'); click('back');
    shows('本机语音'); click('back');
});
