// The Monday screen. Every figure comes from the API; this file only lays them out.
(function () {
  'use strict';

  var TOP = 5;
  var OPEN_EVIDENCE = 3;
  var SNOOZE_DAYS = 3;
  var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  var saved = {};
  // the figures last shown, so the print sheet can be written from them without asking again
  var last = {};
  var showAll = false;
  var lastActions = null;
  var LOG_LINES = 5;
  var loadNumber = 0;

  function $(selector) { return document.querySelector(selector); }

  // el('p', {class: 'x'}, 'text', child) - text always goes in as text, never as HTML
  function el(tag, attributes) {
    var node = document.createElement(tag);
    Object.keys(attributes || {}).forEach(function (key) { node.setAttribute(key, attributes[key]); });
    for (var i = 2; i < arguments.length; i++) {
      var child = arguments[i];
      if (child === null || child === undefined || child === '') continue;
      node.appendChild(typeof child === 'object' ? child : document.createTextNode(String(child)));
    }
    return node;
  }

  function fill(node, children) {
    node.textContent = '';
    children.forEach(function (child) { node.appendChild(typeof child === 'string' ? document.createTextNode(child) : child); });
  }

  /* formatting */

  function count(value) { return Number(value).toLocaleString('en-US'); }

  function money(value) {
    return '$' + Number(value).toLocaleString('en-US', { maximumFractionDigits: 0 });
  }

  function percent(value) {
    return value === null || value === undefined ? 'n/a' : Number(value).toFixed(1) + '%';
  }

  // "2026-12-11" -> "11 Dec 2026". no Date object, so no time zone surprises
  function day(text) {
    var parts = String(text).slice(0, 10).split('-');
    return Number(parts[2]) + ' ' + MONTHS[Number(parts[1]) - 1] + ' ' + parts[0];
  }

  // dates inside a sentence, written like the rest of the page and kept on one line
  function readable(text) {
    return text.replace(/\d{4}-\d{2}-\d{2}/g, function (date) { return day(date).replace(/ /g, ' '); });
  }

  function bar(pct) {
    var inner = el('span', { class: 'fill' });
    inner.style.width = Math.max(0, Math.min(100, pct)) + '%';
    return el('span', { class: 'track', 'aria-hidden': 'true' }, inner);
  }

  /* talking to the server */

  // call(path) reads, call(path, {..}) posts JSON, call(path, null, 'DELETE') deletes
  function call(path, body, method) {
    var options = { credentials: 'same-origin', headers: { Accept: 'application/json' } };
    if (method) options.method = method;
    if (body !== undefined && body !== null) {
      options.method = 'POST';
      options.headers['Content-Type'] = 'application/json';
      options.body = JSON.stringify(body);
    }
    return fetch(path, options).then(function (response) {
      return response.json().catch(function () { return {}; }).then(function (data) {
        if (response.ok) return data;
        var reason = response.status === 401 ? 'Sign-in is needed. Reload the page.' : data.error;
        throw new Error(reason || 'The server answered ' + response.status + '.');
      });
    }, function () {
      throw new Error('The server did not answer.');
    });
  }

  function notice(text, bad) {
    var box = $('#notice');
    box.textContent = text || '';
    box.className = bad ? 'bad' : '';
  }

  function sectionError(node, what, error) {
    node.textContent = '';
    node.appendChild(el(node.tagName === 'UL' || node.tagName === 'OL' ? 'li' : 'p', { class: 'error' },
      'Could not load ' + what + '. ' + error.message));
  }

  function failTable(selector, what, error) {
    fill($(selector), [el('tr', {}, el('td', { colspan: '6', class: 'error' }, 'Could not load ' + what + '. ' + error.message))]);
  }

  /* headline cards */

  function card(id, big, sub, tone) {
    var node = $(id);
    node.querySelector('.big').textContent = big;
    node.querySelector('.big').className = 'big' + (tone ? ' ' + tone : '');
    node.querySelector('.sub').textContent = sub;
  }

  function latenessText(effect, mode) {
    var difference = effect.difference;
    if (difference === 0) return 'Late suppliers do not change it';
    if (difference < 0) return 'Counting late suppliers lowers it by ' + money(-difference);
    return mode === 'promised'
      ? 'Allowing for late suppliers adds ' + money(difference)
      : money(difference) + ' of it comes from supplier lateness';
  }

  // the whole of Monday in one sentence, from the figures already on the page
  function showHero() {
    var plan = last.plan, data = lastActions;
    if (!plan || !data) return;
    var totals = plan.totals;
    $('#hero-line').textContent = 'On ' + day(plan.asOf) + ' we can pack ' + count(totals.buildableBaskets) + ' of ' +
      count(totals.plannedBaskets) + ' planned baskets (' + percent(totals.buildablePct) + '). ' +
      'Of ' + plural(data.actions.length, 'action', 'actions') + ', ' + plural(data.decisionOrder.length, 'is', 'are') +
      ' waiting for Sam, with ' + money(totals.revenueAtRisk) + ' at risk.';
  }

  function showPlanCards(plan) {
    last.plan = plan;
    var totals = plan.totals;
    card('#card-baskets', percent(totals.buildablePct),
      count(totals.buildableBaskets) + ' of ' + count(totals.plannedBaskets) + ' planned, ' + count(totals.shortfallBaskets) + ' short');
    card('#card-risk', money(totals.revenueAtRisk), latenessText(plan.supplierLatenessEffect, plan.mode),
      totals.revenueAtRisk > 0 ? 'risk' : '');
    showHero();
  }

  function showSummaryCards(summary) {
    var late = summary.lateSalesOrders;
    card('#card-late', count(late.count),
      percent(late.pct) + ' of ' + count(late.totalOrders) + ' orders (' + count(late.deliveredLate) + ' delivered late, ' + count(late.openOverdue) + ' open and overdue)');
    var expiry = summary.expiry;
    card('#card-expiry', percent(expiry.expiring.pct),
      'of units expire within ' + summary.minDays + ' days. Already expired: ' + percent(expiry.expired.pct) + ' (' + count(expiry.expired.quantity) + ' units)');
  }

  var SKIP_WORDS = { expired: 'already expired', tooSoon: 'too close to expiry', held: 'on quality hold' };

  /* decisions */

  function decide(action, decision, button) {
    var body = { decision: decision, note: '' };
    if (decision === 'snooze') body.days = SNOOZE_DAYS;
    button.disabled = true;
    notice('Saving your decision...');
    call('actions/' + encodeURIComponent(action.id) + '/decision', body)
      .then(function () { return loadActions(); })
      .then(function () { notice(''); })
      .catch(function (error) {
        button.disabled = false;
        notice('Not saved. ' + error.message, true);
      });
  }

  function button(label, action, decision, describe) {
    var node = el('button', { type: 'button', 'aria-label': describe + ': ' + action.title }, label);
    node.addEventListener('click', function () { decide(action, decision, node); });
    return node;
  }

  // the evidence behind an action, from the same numbers the plan used: a short reason, then up to five lines
  function evidenceNode(action) {
    var explain = action.explain;
    if (!explain) return null;
    var list = el('ul', { class: 'evidence-lines' }, ...explain.lines.map(function (line) { return el('li', {}, readable(line)); }));
    // the decide-by date is not one of the evidence lines, so it gets a line of its own under them
    var decideBy = action.decideByText ? el('p', { class: 'decide-by' }, readable(action.decideByText)) : null;
    var box = el('details', { class: 'evidence', 'data-action': action.id }, el('summary', {}, 'Why this action? Show the evidence'), list, decideBy);
    return box;
  }

  // "decide by 14 Dec 2026", or "today" on the plan's own date; nothing when the action has no honest date
  function decideByText(action) {
    if (!action.decideBy) return '';
    var asOf = lastActions ? lastActions.asOf : '';
    return ', decide by ' + (action.decideBy === String(asOf).slice(0, 10) ? 'today' : day(action.decideBy));
  }

  function actionItem(action) {
    var tone = action.severity === 1 ? 'risk' : action.severity === 2 ? 'watch' : 'count';
    var reason = readable(action.explain ? action.explain.why : action.why);
    var why = el('p', { class: 'why', title: reason, tabindex: '0' }, reason);
    var item = el('li', {},
      el('p', { class: 'name' }, el('span', { class: 'tag ' + tone }, 'Priority ' + action.severity), action.title),
      why,
      evidenceNode(action),
      el('div', { class: 'row' },
        el('span', { class: 'meta', title: action.decideByText || '' }, action.suggestedOwner + ', due ' + day(action.dueDate) + decideByText(action) + ', ' + money(action.moneyAtStake) + ' at stake'),
        button('Approve', action, 'approve', 'Approve'),
        button('Snooze ' + SNOOZE_DAYS + ' days', action, 'snooze', 'Snooze ' + SNOOZE_DAYS + ' days'),
        button('Dismiss', action, 'dismiss', 'Dismiss')));
    // two lines until asked for the rest
    why.addEventListener('click', function () { item.classList.toggle('open'); });
    why.addEventListener('keydown', function (event) {
      if (event.key === 'Enter') item.classList.toggle('open');
    });
    return item;
  }

  // takes the decision back through the server, so the log and the issue follow
  function undo(id, title, buttonNode) {
    buttonNode.disabled = true;
    notice('Undoing...');
    call('decisions/undo', { id: id })
      .then(function (result) { return loadActions().then(function () { notice(result.message); }); })
      .catch(function (error) {
        buttonNode.disabled = false;
        notice('Not undone. ' + error.message, true);
      });
  }

  function undoButton(id, title) {
    var node = el('button', { type: 'button', 'aria-label': 'Undo: ' + title }, 'Undo');
    node.addEventListener('click', function () { undo(id, title, node); });
    return node;
  }

  function doneItem(action) {
    var decision = action.decision;
    var state = decision.state === 'snoozed' ? 'snoozed until ' + day(decision.until) : decision.state;
    return el('li', {}, el('span', {}, action.title + ' (' + state + ')'), undoButton(action.id, action.title));
  }

  /* decisions today */

  function logItem(entry, canUndo) {
    var word = entry.decision.charAt(0).toUpperCase() + entry.decision.slice(1);
    var text = entry.time.slice(11, 16) + ' ' + word + ': ' + entry.action + ' (' + (entry.channel === 'phone' ? 'phone' : 'page') + ')';
    var item = el('li', entry.undone ? { class: 'undone' } : {}, el('span', {}, text + (entry.undone ? ', undone' : '')));
    if (!entry.undone && canUndo) item.appendChild(undoButton(entry.actionId, entry.action));
    return item;
  }

  function showLog(data) {
    // the times are UTC, so the day is too, and the phone's LOG says the same
    var today = new Date().toISOString().slice(0, 10);
    var seen = {};
    var entries = data.decisions.filter(function (entry) { return entry.time.slice(0, 10) === today; });
    $('#log-count').textContent = '(' + entries.length + ')';
    // newest first, so the first live entry of an action is the one an undo takes back
    var items = entries.map(function (entry) {
      var canUndo = !entry.undone && !seen[entry.actionId];
      if (!entry.undone) seen[entry.actionId] = true;
      return logItem(entry, canUndo);
    });
    // the newest few are shown, the box does not scroll
    if (items.length > LOG_LINES) items = items.slice(0, LOG_LINES).concat(el('li', { class: 'empty' }, (entries.length - LOG_LINES) + ' older not shown.'));
    fill($('#log'), items.length ? items : [el('li', { class: 'empty' }, 'No decisions yet today.')]);
  }

  function loadLog() {
    return call('decisions?limit=50').then(showLog, function (error) { sectionError($('#log'), 'the decisions', error); });
  }

  function showActions(data) {
    lastActions = data;
    last.actions = data;
    var byId = {};
    data.actions.forEach(function (action) { byId[action.id] = action; });
    var waiting = data.decisionOrder.map(function (id) { return byId[id]; });
    var shown = showAll ? waiting : waiting.slice(0, TOP);

    $('#open-count').textContent = '(' + waiting.length + ' open)';
    fill($('#todo'), shown.length ? shown.map(actionItem) : [el('li', { class: 'empty' }, 'Nothing is waiting on you.')]);
    // the top actions show their evidence from the start: the numbers can be checked, not just trusted
    Array.prototype.slice.call(document.querySelectorAll('#todo details.evidence'), 0, OPEN_EVIDENCE)
      .forEach(function (details) { details.open = true; });
    showHero();

    var more = $('#more');
    more.hidden = waiting.length <= TOP;
    more.textContent = showAll ? 'Show the top ' + TOP + ' only' : 'Show all ' + waiting.length;

    var approved = data.actions.filter(function (action) { return action.decision.state === 'approved'; });
    $('#approved-count').textContent = '(' + approved.length + ')';
    fill($('#approved'), approved.length ? approved.map(doneItem) : [el('li', { class: 'empty' }, 'None yet.')]);

    $('#aside-count').textContent = '(' + data.hidden.length + ')';
    fill($('#aside'), data.hidden.length ? data.hidden.map(doneItem) : [el('li', { class: 'empty' }, 'None.')]);
    loadLog();
  }

  function loadActions() {
    return call('actions').then(showActions);
  }

  /* quality holds */

  function signed(value) {
    return (value > 0 ? '+' : value < 0 ? '-' : '') + count(Math.abs(value));
  }

  function showHolds(data) {
    last.holds = data;
    var banner = $('#hold-banner');
    banner.hidden = data.count === 0;
    if (data.count === 0) return;
    var change = data.impact.basketsChange;
    $('#hold-text').textContent = data.count + (data.count === 1 ? ' lot' : ' lots') + ' on hold, plan changed by ' + signed(change) + ' baskets';
    fill($('#hold-list'), data.holds.map(function (hold) {
      var release = el('button', { type: 'button', 'aria-label': 'Release lot ' + hold.lotId.slice(0, 8) }, 'Release');
      release.addEventListener('click', function () { releaseHold(hold.lotId, release); });
      return el('li', { title: hold.reason + ' (' + hold.heldBy + ', ' + hold.heldAt.slice(0, 16).replace('T', ' ') + ' UTC)' },
        hold.lotId.slice(0, 8) + ' ' + hold.partName + ', ' + count(hold.quantity) + ' units', release);
    }));
  }

  function placeHold(lotId, buttonNode) {
    var reason = $('#hold-form').elements.reason.value.trim();
    buttonNode.disabled = true;
    notice('Putting the lot on hold...');
    call('holds', { lotId: lotId, reason: reason || 'quality hold' })
      .then(function () { return load(); })
      .then(function () { notice(''); })
      .catch(function (error) {
        buttonNode.disabled = false;
        notice('Not held. ' + error.message, true);
      });
  }

  function releaseHold(lotId, buttonNode) {
    buttonNode.disabled = true;
    notice('Releasing the lot...');
    call('holds/' + encodeURIComponent(lotId), null, 'DELETE')
      .then(function () { return load(); })
      .then(function () { notice(''); })
      .catch(function (error) {
        buttonNode.disabled = false;
        notice('Not released. ' + error.message, true);
      });
  }

  $('#hold-release-all').addEventListener('click', function (event) {
    var node = event.target;
    node.disabled = true;
    notice('Releasing every hold...');
    call('holds', null, 'DELETE')
      .then(function () { return load(); })
      .then(function () { notice(''); })
      .catch(function (error) { notice('Not released. ' + error.message, true); })
      .then(function () { node.disabled = false; });
  });

  function holdButton(lot) {
    var node = el('button', { type: 'button', 'aria-label': (lot.held ? 'Release lot ' : 'Hold lot ') + lot.uid.slice(0, 8) }, lot.held ? 'Release' : 'Hold');
    node.addEventListener('click', function () { (lot.held ? releaseHold : placeHold)(lot.uid, node); });
    return node;
  }

  function showExpiring(data) {
    last.expiring = data;
    fill($('#expiring tbody'), data.lots.map(function (lot) {
      return el('tr', { class: lot.held ? 'held' : '' },
        el('td', { title: lot.uid }, lot.uid.slice(0, 8)),
        el('td', { title: lot.part, 'data-label': 'Part' }, lot.partName),
        el('td', { class: 'num', 'data-label': 'Units' }, count(lot.quantity)),
        el('td', { class: 'num', 'data-label': 'Expires' }, day(lot.expirationDate)),
        el('td', {}, holdButton(lot)));
    }));
  }

  /* store orders: which waiting orders can still ship */

  var ORDER_PAGE = 25;
  var VERDICT_WORDS = { SHIPS_NOW: 'Ships now', SHIPS_WHEN: 'Ships when', BLOCKED: 'Blocked' };
  var VERDICT_MARKS = { SHIPS_NOW: '\u2713', SHIPS_WHEN: '\u2192', BLOCKED: '\u2715' };
  var VERDICT_CLASS = { SHIPS_NOW: 'now', SHIPS_WHEN: 'when', BLOCKED: 'blocked' };
  var orders = { filter: 'all', q: '', only: null, shown: 0, matching: 0, verdicts: null, loading: 0 };

  function ordersPath(offset) {
    var parts = ['limit=' + ORDER_PAGE, 'offset=' + offset];
    if (orders.only) {
      parts.push('ids=' + encodeURIComponent(orders.only.join(',')));
    } else {
      if (orders.filter === 'LATE') parts.push('alreadyLate=true');
      else if (orders.filter !== 'all') parts.push('verdict=' + orders.filter);
      if (orders.q) parts.push('q=' + encodeURIComponent(orders.q));
    }
    return 'orders?' + parts.join('&');
  }

  function verdictNode(row) {
    var node = el('span', { class: 'verdict ' + VERDICT_CLASS[row.verdict], title: VERDICT_WORDS[row.verdict] },
      el('span', { class: 'mark', 'aria-hidden': 'true' }, VERDICT_MARKS[row.verdict]), VERDICT_WORDS[row.verdict]);
    if (row.alreadyLate) node.appendChild(el('span', { class: 'late-flag', title: 'Its promised ship date has passed' }, 'already late'));
    return node;
  }

  function heldUpBy(row) {
    if (row.verdict === 'BLOCKED') return row.limitingPartName + ', short ' + count(row.shortfall);
    if (row.verdict === 'SHIPS_WHEN') return row.supplier ? 'delivery from ' + row.supplier : 'a delivery';
    return 'nothing';
  }

  // most rows are held up by nothing: a dim dash, with the word in the title, keeps the others visible
  function heldUpCell(row) {
    var text = heldUpBy(row);
    if (text !== 'nothing') return el('td', { 'data-label': 'Held up by' }, text);
    return el('td', { 'data-label': 'Held up by', title: text }, el('span', { class: 'sub' }, '\u2013'));
  }

  function orderRows(rows) {
    var nodes = [];
    rows.forEach(function (row) {
      var open = el('button', { type: 'button', 'aria-expanded': 'false', title: 'Why this verdict' }, row.orderId.slice(0, 8));
      var line = el('tr', { class: 'order-row' },
        el('td', {}, open),
        el('td', { 'data-label': 'Store' }, row.customer || row.customerId),
        el('td', { 'data-label': 'Basket', title: row.product }, row.product),
        el('td', { class: 'num', 'data-label': 'Promised' }, day(row.promiseDate)),
        el('td', { 'data-label': 'Verdict' }, verdictNode(row)),
        el('td', { class: 'num', 'data-label': 'Ships' }, row.shipDate ? day(row.shipDate) : 'not covered'),
        heldUpCell(row));
      function toggle() {
        var next = line.nextSibling;
        if (next && next.classList && next.classList.contains('evidence-row')) {
          next.remove();
          open.setAttribute('aria-expanded', 'false');
          return;
        }
        open.setAttribute('aria-expanded', 'true');
        var holder = el('tr', { class: 'evidence-row' }, el('td', { colspan: '7' }, 'Loading...'));
        line.parentNode.insertBefore(holder, line.nextSibling);
        call('orders/' + encodeURIComponent(row.orderId)).then(function (full) {
          fill(holder.firstChild, [el('strong', {}, 'Why this verdict'), el('ul', {}, ...full.evidence.map(function (text) { return el('li', {}, text); }))]);
        }).catch(function (error) {
          fill(holder.firstChild, [el('span', { class: 'error' }, error.message)]);
        });
      }
      open.addEventListener('click', function (event) { event.stopPropagation(); toggle(); });
      line.addEventListener('click', toggle);
      nodes.push(line);
    });
    return nodes;
  }

  function showOrders(data, append) {
    last.orders = data;
    var summary = data.summary, verdicts = summary.verdicts;
    fill($('#orders-strip'), [
      el('li', { class: 'verdict now' }, el('span', { class: 'mark', 'aria-hidden': 'true' }, VERDICT_MARKS.SHIPS_NOW), el('strong', {}, count(verdicts.SHIPS_NOW.orders)), ' ships now'),
      el('li', { class: 'verdict when' }, el('span', { class: 'mark', 'aria-hidden': 'true' }, VERDICT_MARKS.SHIPS_WHEN), el('strong', {}, count(verdicts.SHIPS_WHEN.orders)), ' ships when a delivery arrives'),
      el('li', { class: 'verdict blocked' }, el('span', { class: 'mark', 'aria-hidden': 'true' }, VERDICT_MARKS.BLOCKED), el('strong', {}, count(verdicts.BLOCKED.orders)), ' blocked'),
      el('li', {}, el('strong', {}, count(summary.alreadyLate.orders)), ' already late (' + count(summary.alreadyLate.stillShip.orders) + ' of them can still ship)'),
      el('li', { class: 'sub' }, count(summary.orders) + ' open orders, ' + count(summary.baskets) + ' baskets, ' + money(summary.revenue))]);
    var body = $('#orders tbody');
    var nodes = orderRows(data.rows);
    if (!append) fill(body, nodes.length ? nodes : [el('tr', {}, el('td', { colspan: '7', class: 'empty' }, 'No order matches.'))]);
    else nodes.forEach(function (node) { body.appendChild(node); });
    orders.shown = (append ? orders.shown : 0) + data.rows.length;
    orders.matching = data.matching;
    var more = $('#orders-more');
    more.textContent = '';
    if (orders.shown < orders.matching) {
      var button = el('button', { type: 'button' }, 'Show ' + Math.min(ORDER_PAGE, orders.matching - orders.shown) + ' more');
      button.addEventListener('click', function () {
        button.disabled = true;
        call(ordersPath(orders.shown)).then(function (next) { showOrders(next, true); })
          .catch(function (error) { button.disabled = false; notice(error.message, true); });
      });
      more.appendChild(document.createTextNode('Showing ' + count(orders.shown) + ' of ' + count(orders.matching) + '. '));
      more.appendChild(button);
    } else if (orders.matching) {
      more.textContent = 'Showing all ' + count(orders.matching) + '.';
    }
  }

  function loadOrders() {
    var mine = ++orders.loading;
    return call(ordersPath(0)).then(function (data) {
      if (mine === orders.loading) showOrders(data, false);
      return data;
    });
  }

  function showOnly(ids) {
    orders.only = ids;
    orders.filter = 'all';
    orders.q = '';
    if (orders.note) orderNote(orders.note.text, orders.note.ids, orders.note.kind);
    $('#orders-controls').elements.q.value = '';
    syncFilterButtons();
    loadOrders().catch(function (error) { notice(error.message, true); });
    $('#orders').scrollIntoView({ block: 'nearest' });
  }

  function syncFilterButtons() {
    document.querySelectorAll('#orders-filters button').forEach(function (node) {
      node.setAttribute('aria-pressed', String(!orders.only && node.getAttribute('data-filter') === orders.filter));
    });
  }

  // the note under the strip: orders that changed verdict, from a hold, a date change or a what-if
  function orderNote(text, ids, kind) {
    var note = $('#orders-note');
    if (!text) {
      if (kind && note.getAttribute('data-kind') !== kind) return;
      orders.note = null;
      note.hidden = true;
      note.textContent = '';
      note.removeAttribute('data-kind');
      return;
    }
    orders.note = { text: text, ids: ids, kind: kind };
    var nodes = [text + ' '];
    if (ids && ids.length) {
      var show = el('button', { type: 'button', class: 'link' }, 'Show them');
      show.addEventListener('click', function () { showOnly(ids); });
      nodes.push(show);
    }
    if (orders.only) {
      var all = el('button', { type: 'button', class: 'link' }, 'Show all orders');
      all.addEventListener('click', function () { orders.only = null; syncFilterButtons(); loadOrders(); orderNote(orders.note.text, orders.note.ids, orders.note.kind); });
      nodes.push(' ', all);
    }
    var dismiss = el('button', { type: 'button', class: 'link', title: 'Hide this note' }, 'Dismiss');
    dismiss.addEventListener('click', function () { orderNote('', null, null); });
    nodes.push(' ', dismiss);
    fill(note, nodes);
    note.setAttribute('data-kind', kind || 'change');
    note.hidden = false;
  }

  function noteVerdictChanges(before, after) {
    if (!before) return;
    var ids = Object.keys(after).filter(function (id) { return before[id] && before[id] !== after[id]; });
    // a load that finds nothing new leaves the last note where it is, until it is dismissed or something else changes
    if (ids.length) orderNote(count(ids.length) + (ids.length === 1 ? ' order' : ' orders') + ' changed verdict.', ids, 'change');
  }

  function noteWhatIf(result) {
    var changed = result.ordersChanged || [];
    if (!(result.days > 0)) return orderNote('', null, 'whatif');
    var text = 'If ' + result.name + ' is ' + result.days + (result.days === 1 ? ' day' : ' days') + ' late: ' + count(changed.length)
      + (changed.length === 1 ? ' order changes' : ' orders change') + ' verdict, ' + count(result.ordersShipLater || 0) + ' ship later. Nothing is saved.';
    orderNote(text, changed.map(function (item) { return item.orderId; }), 'whatif');
  }

  document.querySelectorAll('#orders-filters button').forEach(function (node) {
    node.addEventListener('click', function () {
      orders.filter = node.getAttribute('data-filter');
      orders.only = null;
      syncFilterButtons();
      loadOrders().catch(function (error) { notice(error.message, true); });
    });
  });

  var ordersTimer;
  $('#orders-controls').addEventListener('input', function (event) {
    orders.q = event.target.value.trim();
    orders.only = null;
    syncFilterButtons();
    clearTimeout(ordersTimer);
    ordersTimer = setTimeout(function () { loadOrders().catch(function (error) { notice(error.message, true); }); }, 250);
  });
  $('#orders-controls').addEventListener('submit', function (event) { event.preventDefault(); });

  /* what changed since the plan was last marked as reviewed */

  function timeOf(stamp) { return day(stamp) + ' ' + String(stamp).slice(11, 16) + ' UTC'; }

  function plural(n, one, many) { return n + ' ' + (n === 1 ? one : many); }

  function showChanges(data) {
    last.changes = data;
    var box = $('#changes-body');
    if (!data.hasSnapshot) {
      fill(box, [el('p', { class: 'empty' }, data.message)]);
      return;
    }
    var items = [];
    var packable = data.packable;
    items.push(el('li', { class: packable.change < 0 ? 'worse' : packable.change > 0 ? 'better' : '' },
      'Packable baskets: ', el('strong', {}, count(packable.now)), ' (' + (packable.change === 0 ? 'no change' : signed(packable.change)) + ')'));
    var risk = data.revenueAtRisk;
    items.push(el('li', { class: risk.change > 0 ? 'worse' : risk.change < 0 ? 'better' : '' },
      'Revenue at risk: ', el('strong', {}, money(risk.now)), ' (' + (risk.change === 0 ? 'no change' : (risk.change > 0 ? '+' : '-') + money(Math.abs(risk.change))) + ')'));
    if (data.dateChanged) items.push(el('li', {}, 'Date moved from ' + day(data.since.asOf) + ' to ' + day(data.asOf)));
    if (data.newActions.length) items.push(el('li', { title: data.newActions.map(function (a) { return a.title; }).join('\n') }, plural(data.newActions.length, 'new action', 'new actions') + ': ' + data.newActions.slice(0, 2).map(function (a) { return a.title; }).join('; ') + (data.newActions.length > 2 ? ' ...' : '')));
    if (data.goneActions.length) items.push(el('li', { title: data.goneActions.map(function (a) { return a.title; }).join('\n') }, plural(data.goneActions.length, 'action', 'actions') + ' gone: ' + data.goneActions.slice(0, 2).map(function (a) { return a.title; }).join('; ') + (data.goneActions.length > 2 ? ' ...' : '')));
    if (data.decisionsMade.length) items.push(el('li', { title: data.decisionsMade.map(function (d) { return d.title + ': ' + d.was + ' to ' + d.now; }).join('\n') }, plural(data.decisionsMade.length, 'decision', 'decisions') + ' made since: ' + data.decisionsMade.slice(0, 2).map(function (d) { return d.id + ' ' + d.now; }).join('; ')));
    if (data.holdsAdded.length) items.push(el('li', {}, plural(data.holdsAdded.length, 'hold', 'holds') + ' added: ' + data.holdsAdded.map(function (id) { return id.slice(0, 8); }).join(', ')));
    if (data.holdsReleased.length) items.push(el('li', {}, plural(data.holdsReleased.length, 'hold', 'holds') + ' released: ' + data.holdsReleased.map(function (id) { return id.slice(0, 8); }).join(', ')));
    if (data.humidityOpened.length) items.push(el('li', { class: 'worse' }, el('strong', {}, 'Humidity alert opened'), ' at ' + data.humidityOpened.join(', ')));
    if (data.humidityClosed.length) items.push(el('li', {}, 'Humidity alert closed at ' + data.humidityClosed.join(', ')));
    if (!data.changed) items.push(el('li', {}, 'Nothing else has changed.'));
    fill(box, [el('p', { class: 'since' }, 'Compared with ' + timeOf(data.since.savedAt) + ' (plan as of ' + day(data.since.asOf) + ')'), el('ul', {}, ...items)]);
  }

  $('#mark-reviewed').addEventListener('click', function (event) {
    var node = event.target;
    node.disabled = true;
    notice('Saving the plan as reviewed...');
    call('reviewed', {})
      .then(function () { return call('changes'); })
      .then(function (data) { showChanges(data); notice('Marked as reviewed. Tomorrow this panel shows what is different from now.'); })
      .catch(function (error) { notice('Not saved. ' + error.message, true); })
      .then(function () { node.disabled = false; });
  });

  /* delivery slack */

  function showSlack(data) {
    var worst = 1;
    data.suppliers.forEach(function (supplier) {
      supplier.basketsLostByDay.forEach(function (step) { worst = Math.max(worst, step.basketsLost); });
    });
    fill($('#slack tbody'), data.suppliers.map(function (supplier) {
      var steps = supplier.basketsLostByDay.map(function (step) {
        var node = el('span', { title: step.days + (step.days === 1 ? ' day late: ' : ' days late: ') + count(step.basketsLost) + ' baskets lost' });
        if (step.basketsLost > 0) { node.style.height = Math.max(2, Math.round(26 * step.basketsLost / worst)) + 'px'; } else { node.className = 'none'; }
        return node;
      });
      var slack = supplier.openDeliveries === 0 ? 'none open'
        : supplier.slackAtLeast ? data.maxDays + '+ days'
        : supplier.slackDays + (supplier.slackDays === 1 ? ' day' : ' days');
      return el('tr', { class: supplier.weakest ? 'weakest' : '' },
        el('td', {}, supplier.name + (supplier.weakest ? ' (weakest)' : '')),
        el('td', { class: 'num slackdays' + (supplier.zeroSlack ? ' zero' : ''), 'data-label': 'Slack' }, slack + (supplier.zeroSlack ? ' - none' : '')),
        el('td', { 'data-label': 'Baskets lost' }, el('span', { class: 'steps', role: 'img', 'aria-label': 'Baskets lost for 1 to 10 days late: ' +
          supplier.basketsLostByDay.map(function (step) { return step.basketsLost; }).join(', ') }, ...steps)),
        el('td', { class: 'num', 'data-label': 'Open' }, count(supplier.openDeliveries)));
    }));
    $('#slack-summary').textContent = data.summary;
    var form = $('#whatif');
    if (form.elements.supplier.options.length !== data.suppliers.length) {
      fill(form.elements.supplier, data.suppliers.map(function (supplier) {
        return el('option', { value: supplier.supplierId }, supplier.name);
      }));
    }
    runWhatIf();
  }

  var whatIfNumber = 0;
  var whatIfTimer = null;

  function runWhatIf() {
    var form = $('#whatif').elements;
    var mine = ++whatIfNumber;
    form.shown.textContent = form.days.value;
    var box = $('#whatif-result');
    if (!form.supplier.value) return;
    call('slack?supplier=' + encodeURIComponent(form.supplier.value) + '&days=' + encodeURIComponent(form.days.value)).then(function (result) {
      if (mine !== whatIfNumber) return;
      var nodes = [el('p', {}, el('strong', {}, result.name + ', ' + result.days + (result.days === 1 ? ' day late: ' : ' days late: ')),
        count(result.packable) + ' of ' + count(result.planned) + ' baskets can be packed (now ' + count(result.packableToday) + ', ',
        el('span', { class: result.change < 0 ? 'risk' : '' }, signed(result.change)), ').')];
      var first = result.firstFailingBasket;
      nodes.push(el('p', { class: 'sub' }, first
        ? 'Revenue at risk ' + money(result.revenueAtRisk) + ' (' + (result.revenueChange >= 0 ? '+' : '-') + money(Math.abs(result.revenueChange)) + '). First to fail: '
          + first.basket + ' on ' + day(first.needDate) + ', short of ' + first.limitingPartName + '.'
        : 'No basket gets worse.'));
      fill(box, nodes);
      noteWhatIf(result);
    }).catch(function (error) {
      if (mine === whatIfNumber) fill(box, [el('p', { class: 'error' }, error.message)]);
    });
  }

  $('#whatif').addEventListener('input', function () {
    $('#whatif').elements.shown.textContent = $('#whatif').elements.days.value;
    clearTimeout(whatIfTimer);
    whatIfTimer = setTimeout(runWhatIf, 150);
  });
  $('#whatif').addEventListener('submit', function (event) { event.preventDefault(); });
  $('#hold-form').addEventListener('submit', function (event) { event.preventDefault(); });

  /* baskets, suppliers */

  function showBaskets(plan) {
    fill($('#baskets tbody'), plan.baskets.map(function (basket) {
      var limit = basket.limitingParts[0];
      var others = basket.limitingParts.length - 1;
      return el('tr', {},
        el('td', {}, basket.name),
        el('td', { class: 'wide' }, el('span', { class: 'meter' }, bar(basket.buildablePct),
          el('span', {}, count(basket.buildable) + ' of ' + count(basket.planned)))),
        el('td', { class: 'num' + (basket.revenueAtRisk > 0 ? ' risk' : ''), 'data-label': 'At risk' }, money(basket.revenueAtRisk)),
        el('td', { 'data-label': 'Short of' }, limit ? limit.name + (others > 0 ? ' +' + others : '') : 'nothing'));
    }));
  }

  function showSuppliers(plan, summary) {
    var planned = {};
    plan.suppliers.forEach(function (supplier) { planned[supplier.supplierId] = supplier; });
    fill($('#suppliers tbody'), summary.suppliers.list.map(function (supplier) {
      var row = planned[supplier.supplierId];
      return el('tr', {},
        el('td', {}, supplier.name),
        el('td', { class: 'num', 'data-label': 'On time' }, percent(supplier.onTimeVsRequested.pct)),
        el('td', { class: 'num', 'data-label': 'Late vs requested' }, percent(supplier.lateVsRequested.pct)),
        el('td', { class: 'num', 'data-label': 'Late vs committed' }, percent(supplier.lateVsCommitted.pct)),
        el('td', { class: 'num', 'data-label': 'Reliability', title: row.explanation || '' }, row.reliability == null ? 'n/a' : String(row.reliability)),
        el('td', { class: 'num', 'data-label': 'Bad week' }, row.p90DaysLate == null ? 'never late' : Math.round(row.p90DaysLate) + (Math.round(row.p90DaysLate) === 1 ? ' day' : ' days')),
        el('td', { class: 'num', 'data-label': 'Delay used' }, row.delayUsedDays + (row.delayUsedDays === 1 ? ' day' : ' days')),
        el('td', { class: 'num', 'data-label': 'Overdue' }, count(row.overdueShipments)),
        el('td', { class: 'num' + (row.revenueLostIfNeverArrive > 0 ? ' risk' : ''), 'data-label': 'Lost if never' }, money(row.revenueLostIfNeverArrive)));
    }));
  }

  /* revenue and KPI status */

  var STATUS_WORDS = { ok: 'Within limits', watching: 'Watching', warning: 'Warning', unknown: 'No thresholds' };

  function showSales(summary) {
    fill($('#revenue'), summary.revenue.byProduct.map(function (product) {
      return el('li', {},
        el('span', { class: 'label', title: product.name }, product.name),
        bar(product.pctOfLargest),
        el('span', { class: 'num' }, money(product.revenue)));
    }));
    fill($('#kpis'), summary.kpiStatus.map(function (kpi) {
      var tone = kpi.status === 'warning' ? 'risk' : kpi.status === 'watching' ? 'watch' : '';
      return el('li', { class: kpi.status },
        el('span', {}, kpi.label),
        el('strong', { class: tone }, percent(kpi.pct)),
        el('span', { class: tone }, STATUS_WORDS[kpi.status]),
        el('small', {}, 'watch ' + kpi.watchingThreshold + '%, warn ' + kpi.warningThreshold + '%'));
    }));
  }

  /* humidity */

  function showWeather(weather) {
    last.weather = weather;
    var limits = weather.thresholds;
    var nodes = weather.readings.map(function (reading) {
      var tone = reading.level === 'critical' ? 'risk' : reading.level === 'warning' ? 'watch' : '';
      return el('div', { class: 'reading' },
        el('p', { class: 'big ' + tone }, reading.relativeHumidity + '%'),
        el('p', {}, reading.locationId + ': ' + reading.level),
        el('p', { class: 'sub' }, day(reading.readingTime) + ' ' + reading.readingTime.slice(11, 16) + ' UTC, ' + reading.source),
        el('p', { class: reading.issueOpen ? tone || 'watch' : 'sub' }, reading.issueOpen ? 'Alert open for this location' : 'No open alert'));
    });
    if (!nodes.length) nodes = [el('p', { class: 'empty' }, 'No reading for this date.')];
    nodes.push(el('p', { class: 'sub' }, 'Demo limits: warning ' + limits.warning + '%, critical ' + limits.critical + '%. Weather mode: ' + weather.mode + '.'));
    if (weather.attribution) {
      nodes.push(el('p', { class: 'sub', id: 'weather-credit' }, weather.attribution));
    } else if (weather.replaySource === 'synthetic' && weather.baseMode === 'replay') {
      nodes.push(el('p', { class: 'sub', id: 'weather-credit' }, 'Replay plays the made-up series, not real weather.'));
    }
    if (weather.lastError) nodes.push(el('p', { class: 'error' }, 'The last weather reading failed: ' + weather.lastError));
    fill($('#weather'), nodes);
    $('#storm-reset').disabled = !weather.stormLocation;
    $('#settings').elements.weather.value = weather.baseMode;
    saved.weather = weather.baseMode;
  }

  function showDampParts(plan) {
    var names = plan.parts.filter(function (part) { return part.humidityRisk; }).map(function (part) { return part.name; });
    $('#damp').textContent = names.length
      ? names.length + ' damp-sensitive parts stored there (demo list): ' + names.join(', ') + '.'
      : '';

    fill($('#items'), plan.parts.map(function (part) { return el('option', { value: part.part }, part.name); }));
  }

  /* whatsapp */

  // where the stand-in phone is: the setting (an address or a path on this host), or this page's own host name on
  // port 8089. On localhost it stays http://localhost:8089/
  function standIn(number) {
    var base;
    if (saved.standInUrl) {
      base = new URL(saved.standInUrl, location.origin).href;
    } else if (['localhost', '127.0.0.1', '[::1]'].indexOf(location.hostname) >= 0) {
      base = 'http://localhost:8089/';
    } else {
      base = location.protocol + '//' + location.hostname + ':8089/';
    }
    if (base.charAt(base.length - 1) !== '/' && base.indexOf('?') < 0) base += '/';
    return number ? base + '?number=' + encodeURIComponent(number) : base;
  }

  function showWhatsApp(status) {
    $('#wa-mode').value = status.mode;
    saved.whatsapp = status.mode;
    $('#wa-send').disabled = status.mode === 'off';
    $('#wa-time').textContent = status.briefingTime
      ? 'Daily briefing at ' + status.briefingTime + ' UTC (the server clock, not Sam\'s local time).'
      : 'No daily briefing is scheduled. Its time is set in UTC, not in Sam\'s local time.';
    var link = $('#wa-mock');
    link.hidden = status.mode !== 'mock';
    saved.standInUrl = status.standInUrl || '';
    link.href = standIn();
    var nodes = status.messages.map(function (message) {
      var who = message.direction === 'in' ? 'Sam' : 'To Sam';
      var failed = message.state.indexOf('failed') === 0;
      var first = message.text.split('\n')[0];
      return el('li', { title: message.text }, el('strong', {}, who + ' ' + message.at.slice(11, 16) + ' UTC: '), first,
        failed ? el('span', { class: 'error' }, ' ' + message.state) : '');
    });
    if (!nodes.length) nodes = [el('li', { class: 'empty' }, status.mode === 'off' ? 'The channel is off.' : 'No messages yet.')];
    fill($('#wa-log'), nodes);
  }

  $('#wa-mode').addEventListener('change', function (event) {
    var mode = event.target.value;
    change('Switching WhatsApp to ' + mode + '...', function () { return call('whatsapp/settings', { mode: mode }); });
  });

  $('#wa-send').addEventListener('click', function () {
    change('Sending the briefing to Sam...', function () { return call('whatsapp/briefing', {}); });
  });

  $('#wa-test').addEventListener('submit', function (event) {
    event.preventDefault();
    var result = $('#wa-test-result');
    var button = $('#wa-test-send');
    var body = { number: $('#wa-number').value.trim() };
    if ($('#wa-remember').checked) body.remember = true;
    button.disabled = true;
    result.className = 'sub';
    result.textContent = 'Sending...';
    call('whatsapp/test', body).then(function (answer) {
      var nodes = [];
      if (answer.sent) {
        result.className = 'sub';
        nodes.push('Sent to ' + answer.to + ' (' + answer.mode + ').');
        if (answer.standInUrl) {
          nodes.push(' ', el('a', { href: standIn(body.number), target: '_blank', rel: 'noopener' }, 'Open this phone'));
          // another device reaches the stand-in by this machine's address, not by localhost
          if (['localhost', '127.0.0.1', '[::1]'].indexOf(location.hostname) < 0) {
            var address = standIn(body.number);
            nodes.push(' Open on my phone: ', el('input', { type: 'text', readonly: 'readonly', value: address, size: String(address.length), 'aria-label': 'Address of this phone for another device' }));
          }
        }
      } else {
        result.className = 'sub error';
        nodes.push('Not sent. ' + answer.reason + ' ' + answer.fix);
      }
      fill(result, nodes);
      return load();
    }, function (error) {
      result.className = 'sub error';
      result.textContent = 'Not sent. ' + error.message;
    }).then(function () { button.disabled = false; });
  });

  /* settings header */

  function showSettings(plan) {
    var form = $('#settings');
    form.elements.asOf.value = plan.asOf;
    form.elements.minDays.value = plan.minDays;
    form.elements.mode.value = plan.mode;
    saved.asOf = plan.asOf;
    saved.minDays = plan.minDays;
    saved.mode = plan.mode;
    $('#snapshot').textContent = day(plan.asOf);
  }

  function load() {
    var mine = ++loadNumber;
    // a slower, older load must not paint over a newer one
    function current(render) {
      return function (data) {
        if (mine === loadNumber) render(data);
        return data;
      };
    }
    function failed(show) {
      return function (error) {
        if (mine === loadNumber) show(error);
        throw error;
      };
    }

    var plan = call('readiness').then(current(function (data) {
      showSettings(data);
      showPlanCards(data);
      showBaskets(data);
      showDampParts(data);
    }), failed(function (error) {
      card('#card-baskets', 'n/a', 'Could not load. ' + error.message);
      card('#card-risk', 'n/a', 'Could not load. ' + error.message);
      failTable('#baskets tbody', 'the baskets', error);
    }));

    var summary = call('kpis/summary').then(current(function (data) {
      showSummaryCards(data);
      showSales(data);
    }), failed(function (error) {
      card('#card-late', 'n/a', 'Could not load. ' + error.message);
      card('#card-expiry', 'n/a', 'Could not load. ' + error.message);
      sectionError($('#revenue'), 'revenue', error);
    }));

    var suppliers = Promise.all([plan, summary]).then(function (both) {
      if (mine === loadNumber) showSuppliers(both[0], both[1]);
    }, failed(function (error) { failTable('#suppliers tbody', 'the suppliers', error); }));

    var actions = call('actions').then(current(showActions),
      failed(function (error) { sectionError($('#todo'), 'the actions', error); }));

    var weather = call('weather/latest').then(current(showWeather),
      failed(function (error) { sectionError($('#weather'), 'the weather', error); }));

    var holds = call('holds').then(current(showHolds),
      failed(function (error) { notice('Could not load the holds. ' + error.message, true); }));

    var expiring = call('lots/expiring?limit=8').then(current(showExpiring),
      failed(function (error) { failTable('#expiring tbody', 'the lots', error); }));

    var slack = call('slack').then(current(showSlack),
      failed(function (error) { failTable('#slack tbody', 'the delivery slack', error); }));

    var whatsapp = call('whatsapp/status').then(current(showWhatsApp),
      failed(function (error) { sectionError($('#wa-log'), 'the WhatsApp status', error); }));

    var changes = call('changes').then(current(showChanges),
      failed(function (error) { sectionError($('#changes-body'), 'what changed', error); }));

    var desk = loadOrders().then(function (data) { last.orders = data; },
      failed(function (error) { failTable('#orders tbody', 'the store orders', error); }));

    // the verdict of every order, to tell the person which ones moved since the last time
    var verdicts = call('orders?view=verdicts').then(current(function (data) {
      noteVerdictChanges(orders.verdicts, data.verdicts);
      orders.verdicts = data.verdicts;
    }), function () {});

    var misses = call('orders?missesPromise=true&sort=-revenue&limit=10').then(current(function (data) { last.misses = data; }), function () {});

    return Promise.all([plan, summary, suppliers, actions, weather, holds, expiring, slack, whatsapp, changes, desk, verdicts, misses]).then(function () {
      if (mine === loadNumber) {
        $('#refreshed').textContent = 'refreshed ' + new Date().toLocaleTimeString();
        writeSheet();
      }
    }, function () {
      if (mine === loadNumber) $('#refreshed').textContent = 'some parts did not load';
    });
  }

  // The settings call answers at once and the server redoes the cubes, issues and plan in the
  // background. Until that is done the page keeps showing the old figures, all of them, dimmed,
  // then loads every panel again, so old and new numbers are never on screen together
  function waitUntilReady() {
    var started = Date.now();
    document.body.classList.add('recalculating');
    function finish() { document.body.classList.remove('recalculating'); }
    function poll() {
      return call('settings').then(function (current) {
        if (current.state === 'recalculating') {
          if (Date.now() - started > 120000) throw new Error('Still recalculating after two minutes. Press Refresh in a moment.');
          return new Promise(function (resolve) { setTimeout(resolve, 500); }).then(poll);
        }
        if (current.state === 'failed') throw new Error('Recalculating failed. ' + current.error);
        return current;
      });
    }
    return poll().then(function (current) { finish(); return current; }, function (error) { finish(); throw error; });
  }

  function change(message, work) {
    var buttons = document.querySelectorAll('header button');
    buttons.forEach(function (node) { node.disabled = true; });
    notice(message);
    work().then(function () {
      notice('');
    }, function (error) {
      notice(error.message, true);
    }).then(function () {
      buttons.forEach(function (node) { node.disabled = false; });
      return load();
    });
  }

  $('#settings').addEventListener('submit', function (event) {
    event.preventDefault();
    var form = event.target.elements;
    var wanted = { asOf: form.asOf.value, minDays: Number(form.minDays.value), mode: form.mode.value };
    var weather = form.weather.value;
    var changed = {};
    Object.keys(wanted).forEach(function (key) {
      if (wanted[key] !== saved[key]) changed[key] = wanted[key];
    });
    if (!Object.keys(changed).length && weather === saved.weather) {
      notice('Nothing to save.');
      return;
    }
    change('Saving. The plan is being recalculated, which takes a few seconds. The figures below are from before the change.', function () {
      // weather first, so a new date is polled in the mode just chosen
      var first = weather === saved.weather ? Promise.resolve() : call('weather/mode', { mode: weather });
      return first.then(function () {
        return Object.keys(changed).length ? call('settings', changed).then(waitUntilReady) : null;
      });
    });
  });

  $('#storm').addEventListener('click', function () {
    change('Starting a test storm at the warehouse...', function () { return call('weather/storm', {}); });
  });

  $('#storm-reset').addEventListener('click', function () {
    change('Ending the storm...', function () { return call('weather/storm', { reset: true }); });
  });

  $('#refresh').addEventListener('click', load);

  $('#more').addEventListener('click', function () {
    showAll = !showAll;
    if (lastActions) showActions(lastActions);
  });

  /* lot lookup */

  $('#lot-form').addEventListener('submit', function (event) {
    event.preventDefault();
    var box = $('#lot');
    // not elements.item: that name belongs to a method of the collection
    var item = event.target.querySelector('input').value.trim();
    fill(box, [el('p', { class: 'empty' }, 'Looking...')]);
    call('lots/next?item=' + encodeURIComponent(item)).then(function (result) {
      var nodes = [];
      if (result.lot) {
        nodes.push(el('p', {}, el('strong', {}, 'Lot ' + result.lot.uid.slice(0, 8)),
          ' at ' + result.lot.locationId + ', ' + count(result.lot.quantity) + ' units, expires ' + day(result.lot.expirationDate)));
      } else {
        nodes.push(el('p', { class: 'risk' }, 'No lot can be packed.'));
      }
      if (result.lot) {
        var lotNode = el('button', { type: 'button', 'aria-label': 'Hold lot ' + result.lot.uid.slice(0, 8) }, 'Hold this lot');
        lotNode.addEventListener('click', function () { placeHold(result.lot.uid, lotNode); });
        nodes.push(el('p', {}, lotNode));
      }
      nodes.push(el('p', {}, readable(result.why)));
      if (result.skipped.length) {
        nodes.push(el('ul', {}, ...result.skipped.map(function (lot) {
          return el('li', {}, 'Skipped ' + lot.uid.slice(0, 8) + ' (' + count(lot.quantity) + ' units, expires ' + day(lot.expirationDate) + '): ' + (SKIP_WORDS[lot.reason] || lot.reason));
        })));
      }
      fill(box, nodes);
    }).catch(function (error) {
      fill(box, [el('p', { class: 'error' }, error.message)]);
    });
  });

  /* the Monday sheet: one page for the printer. It is written from the figures already on the page */

  var SHEET_ACTIONS = 10;

  function writeSheet() {
    var sheet = $('#print-sheet');
    if (!last.plan || !last.actions) return;
    var totals = last.plan.totals;
    var nodes = [];
    nodes.push(el('h1', {}, 'Monday sheet, ' + day(last.plan.asOf)));
    nodes.push(el('p', {}, 'Minimum ' + last.plan.minDays + ' days left on a lot. Plan: ' +
      (last.plan.mode === 'promised' ? 'suppliers keep their dates' : 'allowing for late suppliers') + '.'));
    nodes.push(el('p', { class: 'question' }, 'Can we pack the plan? ' + count(totals.buildableBaskets) + ' of ' + count(totals.plannedBaskets) +
      ' planned baskets can be packed (' + percent(totals.buildablePct) + '). Revenue at risk: ' + money(totals.revenueAtRisk) + '.'));

    // the actions still waiting, in the order the page shows them
    var byId = {};
    last.actions.actions.forEach(function (action) { byId[action.id] = action; });
    var waiting = last.actions.decisionOrder.map(function (id) { return byId[id]; }).slice(0, SHEET_ACTIONS);
    nodes.push(el('h2', {}, 'Top ' + waiting.length + ' actions'));
    nodes.push(el('ol', {}, ...waiting.map(function (action, index) {
      return el('li', { class: 'action' },
        el('p', { class: 'name' }, (index + 1) + '. ' + action.title + ' (priority ' + action.severity + ', ' + money(action.moneyAtStake) + ' at stake, ' + action.suggestedOwner + ', due ' + day(action.dueDate) + ')'),
        el('p', { class: 'why' }, readable(action.explain ? action.explain.why : action.why)));
    })));

    var calls = last.plan.suppliers.filter(function (supplier) { return supplier.overdueShipments > 0; })
      .sort(function (a, b) { return b.revenueLostIfNeverArrive - a.revenueLostIfNeverArrive || b.overdueShipments - a.overdueShipments; }).slice(0, 5);
    nodes.push(el('h2', {}, 'Orders that will miss their promise'));
    if (last.orders && last.misses) {
      var miss = last.orders.summary.missPromise, desk = last.orders.summary;
      nodes.push(el('p', {}, count(miss.orders) + ' of ' + count(desk.orders) + ' open store orders will miss their promised ship date (' + money(miss.revenue) + '). '
        + count(desk.verdicts.SHIPS_NOW.orders) + ' ship now, ' + count(desk.verdicts.SHIPS_WHEN.orders) + ' ship when a delivery arrives, ' + count(desk.verdicts.BLOCKED.orders) + ' are blocked. Largest ten:'));
      nodes.push(el('ul', {}, ...last.misses.rows.map(function (order) {
        return el('li', {}, order.orderId.slice(0, 8) + ' ' + (order.customer || order.customerId) + ', ' + count(order.quantity) + (order.quantity === 1 ? ' basket, ' : ' baskets, ') + money(order.revenue) + ': promised '
          + day(order.promiseDate) + ', ' + (order.shipDate ? 'ships ' + day(order.shipDate) : 'blocked, short of ' + order.limitingPartName) + (order.alreadyLate ? ' (already late)' : ''));
      })));
    } else {
      nodes.push(el('p', {}, 'The store orders did not load.'));
    }

    nodes.push(el('h2', {}, 'Suppliers to call'));
    if (calls.length) {
      nodes.push(el('table', {}, el('thead', {}, el('tr', {}, el('th', {}, 'Supplier'), el('th', {}, 'Reliability (0 to 100)'), el('th', {}, 'Shipments past ETA'), el('th', {}, 'Revenue lost if they never arrive'))),
        el('tbody', {}, ...calls.map(function (supplier) {
          return el('tr', {}, el('td', {}, supplier.name), el('td', {}, supplier.reliability == null ? 'n/a' : String(supplier.reliability)),
            el('td', {}, count(supplier.overdueShipments)), el('td', {}, money(supplier.revenueLostIfNeverArrive)));
        }))));
    } else {
      nodes.push(el('p', {}, 'No supplier has shipments past their estimated arrival.'));
    }

    nodes.push(el('h2', {}, 'Lots expiring first'));
    if (last.expiring && last.expiring.lots.length) {
      nodes.push(el('ul', {}, ...last.expiring.lots.slice(0, 5).map(function (lot) {
        return el('li', {}, 'Lot ' + lot.uid.slice(0, 8) + ', ' + lot.partName + ', ' + count(lot.quantity) + ' units, expires ' + day(lot.expirationDate) + (lot.held ? ' (on hold)' : ''));
      })));
    } else {
      nodes.push(el('p', {}, 'No lots to show.'));
    }

    nodes.push(el('h2', {}, 'Lots on hold'));
    if (last.holds && last.holds.count) {
      nodes.push(el('p', {}, last.holds.count + (last.holds.count === 1 ? ' lot' : ' lots') + ' on hold, plan changed by ' + signed(last.holds.impact.basketsChange) + ' baskets.'));
      nodes.push(el('ul', {}, ...last.holds.holds.map(function (hold) {
        return el('li', {}, 'Lot ' + hold.lotId.slice(0, 8) + ', ' + hold.partName + ', ' + count(hold.quantity) + ' units: ' + hold.reason);
      })));
    } else {
      nodes.push(el('p', {}, 'No lot is on hold.'));
    }

    nodes.push(el('h2', {}, 'Humidity'));
    if (last.weather && last.weather.readings.length) {
      nodes.push(el('ul', {}, ...last.weather.readings.map(function (reading) {
        return el('li', {}, reading.locationId + ': ' + reading.relativeHumidity + '% (' + reading.level + '), ' + (reading.issueOpen ? 'alert open' : 'no alert open') + ', read ' + timeOf(reading.readingTime));
      })));
    } else {
      nodes.push(el('p', {}, 'No humidity reading for this date.'));
    }
    nodes.push(el('p', { class: 'small' }, 'Business data and the warehouse are synthetic. Figures are the plan as it stood when this sheet was made.'));
    fill(sheet, nodes);
  }

  $('#print-sheet-button').addEventListener('click', function () {
    writeSheet();
    window.print();
  });

  /* the guided tour: nine steps over the real page. It only looks, nothing here changes data */

  var TOUR_STEPS = [
    { target: '#headlines', title: 'The Monday question',
      text: function () {
        return 'Can we pack the plan? Right now ' + $('#card-baskets .big').textContent + ' of the planned baskets can be packed (' + $('#card-baskets .sub').textContent + '), and ' +
          $('#card-risk .big').textContent + ' of revenue is at risk. The other two cards count late sales orders and expiring stock.';
      } },
    { target: '#decisions', title: 'The top action, and why',
      text: function () {
        return 'Actions are ordered by priority first, then by the money at stake. "Why this action?" opens the evidence, and every action with a deadline says "decide by". Approve, snooze or dismiss is Sam\'s call, and Undo takes it back; the tour will not press them.';
      },
      before: function () { var first = $('#todo .evidence'); if (first) first.open = true; } },
    { target: '#orders', title: 'Store orders: which can still ship',
      text: function () {
        var summary = last.orders ? last.orders.summary : null;
        if (!summary) return 'Every open store order gets a verdict: ships now, ships when a delivery arrives, or blocked.';
        return 'Of ' + count(summary.orders) + ' open store orders, ' + count(summary.verdicts.SHIPS_NOW.orders) + ' can ship now, ' + count(summary.verdicts.SHIPS_WHEN.orders)
          + ' ship once a delivery arrives and ' + count(summary.verdicts.BLOCKED.orders) + ' are blocked. ' + count(summary.alreadyLate.orders)
          + ' are already past their promised date. A row opens "Why this verdict", and a hold or a date change shows how many orders changed.';
      } },
    { target: '#suppliers', title: 'The supplier to call',
      text: function () {
        return 'Reliability is a score from 0 to 100 built from how often and how badly a supplier is late. "Overdue" counts shipments past their estimated arrival and "Lost if never" is the revenue that would be at risk if they never come. The most overdue supplier is the call to make first.';
      } },
    { target: '#expiring', title: 'Expiring lots, and a hold',
      text: function () {
        return 'These lots go off first. A quality problem? Hold the lot: the plan stops using it at once, the banner above shows what that costs in baskets, and Release puts it back. Holds are kept with the plan, and a reset clears them.';
      } },
    { target: '#slack', title: 'Delivery slack',
      text: function () {
        return 'How many days late can a supplier run before baskets stop being packable? The slider tries any delay from 0 to 14 days for one supplier. Nothing is saved: it is a what-if.';
      } },
    { target: '#humidity', title: 'The humidity alert',
      text: function () {
        return 'Warehouse humidity above 75% raises a warning and 85% a critical alert, opens an issue in Supply Chain Orchestrator and flags the damp-sensitive parts stored there. The readings replay one recorded week of real weather, shifted to the date of the page.';
      } },
    { target: '#whatsapp', title: 'WhatsApp for Sam',
      text: function () {
        return 'Sam gets the briefing on WhatsApp and can answer with APPROVE 1, UNDO, LOG, WHATIF Ribbon 3, HOLD, RELEASE or CHANGES. The test phone opens from here, and the panel can send a test message to your own number.';
      } },
    { target: 'footer', title: 'The API page and the self-check',
      text: function () {
        return 'Every call is described on the API page, where it can be tried. The self-check page runs about seventeen checks in under a second and says what each one found. That is the end of the tour. Close it, or go back to any step.';
      } }
  ];

  var tour = { index: -1, card: null, target: null, opener: null };

  function tourPlace() {
    var rect = tour.target ? tour.target.getBoundingClientRect() : null;
    // the card goes to the side of the screen the panel is not on
    tour.card.setAttribute('data-place', rect && rect.top + rect.height / 2 > window.innerHeight / 2 ? 'top' : 'bottom');
  }

  function tourShow(index) {
    var previous = TOUR_STEPS[tour.index];
    if (tour.target) tour.target.classList.remove('tour-target');
    if (previous && previous.after) previous.after();
    tour.index = index;
    var step = TOUR_STEPS[index];
    if (step.before) step.before();
    tour.target = document.querySelector(step.target);
    if (tour.target) {
      tour.target.classList.add('tour-target');
      tour.target.scrollIntoView({ block: 'center', behavior: 'auto' });
    }
    var card = tour.card;
    card.querySelector('.step').textContent = 'Step ' + (index + 1) + ' of ' + TOUR_STEPS.length;
    card.querySelector('h2').textContent = step.title;
    card.querySelector('.text').textContent = step.text();
    card.querySelector('.back').disabled = index === 0;
    card.querySelector('.next').textContent = index === TOUR_STEPS.length - 1 ? 'Finish' : 'Next';
    tourPlace();
    card.querySelector('.next').focus();
  }

  function tourKeys(event) {
    if (event.key === 'Escape') { event.preventDefault(); tourClose(); }
    else if (event.key === 'ArrowRight' || event.key === 'ArrowDown') { event.preventDefault(); tourNext(); }
    else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') { event.preventDefault(); tourBack(); }
    else if (event.key === 'Tab') {
      // keep the keyboard inside the card while it is open
      var buttons = Array.prototype.filter.call(tour.card.querySelectorAll('button'), function (node) { return !node.disabled; });
      var at = buttons.indexOf(document.activeElement);
      if (event.shiftKey && at <= 0) { event.preventDefault(); buttons[buttons.length - 1].focus(); }
      else if (!event.shiftKey && at === buttons.length - 1) { event.preventDefault(); buttons[0].focus(); }
    }
  }

  function tourNext() {
    if (tour.index >= TOUR_STEPS.length - 1) tourClose(); else tourShow(tour.index + 1);
  }

  function tourBack() {
    if (tour.index > 0) tourShow(tour.index - 1);
  }

  function tourClose() {
    if (!tour.card) return;
    if (tour.target) tour.target.classList.remove('tour-target');
    var step = TOUR_STEPS[tour.index];
    if (step && step.after) step.after();
    document.removeEventListener('keydown', tourKeys, true);
    window.removeEventListener('resize', tourPlace);
    tour.card.remove();
    tour.card = null; tour.target = null; tour.index = -1;
    if (tour.opener) tour.opener.focus();
    // the tour was asked for in the address: leave a plain address behind, so a reload does not start it again
    if (/[?&]tour=1/.test(location.search) && window.history && history.replaceState) {
      history.replaceState(null, '', location.pathname + location.search.replace(/([?&])tour=1&?/, '$1').replace(/[?&]$/, '') + location.hash);
    }
  }

  function startTour() {
    if (tour.card) return;
    tour.opener = document.activeElement && document.activeElement !== document.body ? document.activeElement : $('#tour-start');
    var card = el('div', { id: 'tour-card', role: 'dialog', 'aria-modal': 'false', 'aria-label': 'Guided tour', 'aria-live': 'polite' },
      el('p', { class: 'step' }), el('h2'), el('p', { class: 'text' }),
      el('div', { class: 'nav' },
        el('button', { type: 'button', class: 'back' }, 'Back'),
        el('button', { type: 'button', class: 'next primary' }, 'Next'),
        el('span', { class: 'spacer' }, 'Arrow keys move, Esc closes'),
        el('button', { type: 'button', class: 'close' }, 'Close')));
    card.querySelector('.back').addEventListener('click', tourBack);
    card.querySelector('.next').addEventListener('click', tourNext);
    card.querySelector('.close').addEventListener('click', tourClose);
    document.body.appendChild(card);
    tour.card = card;
    document.addEventListener('keydown', tourKeys, true);
    window.addEventListener('resize', tourPlace);
    tourShow(0);
  }

  $('#tour-start').addEventListener('click', startTour);

  /* Sam's phone: the stand-in chat beside the board */

  var phoneTimer = null;

  function phoneSignature(data) {
    return data.decisionOrder.join(',') + '|' + data.actions.map(function (action) { return action.decision.state; }).join(',');
  }

  function approvedCount(data) {
    return data.actions.filter(function (action) { return action.decision.state === 'approved'; }).length;
  }

  // while the phone is open, an answer typed there shows up in the list here
  function phoneWatch() {
    clearTimeout(phoneTimer);
    if ($('#phone').hidden) return;
    call('actions').then(function (data) {
      if (!lastActions || phoneSignature(data) !== phoneSignature(lastActions)) {
        var before = lastActions ? approvedCount(lastActions) : 0;
        showActions(data);
        if (approvedCount(data) > before) {
          notice('Approved from the phone. It is now under "Approved, waiting for delivery".');
          $('#approved').scrollIntoView({ behavior: 'smooth', block: 'center' });
          setTimeout(function () { notice(''); }, 6000);
        }
        call('whatsapp/status').then(showWhatsApp, function () {});
      }
    }, function () {}).then(function () {
      phoneTimer = setTimeout(phoneWatch, 3000);
    });
  }

  function openPhone() {
    var open = function () {
      var frame = $('#phone-frame');
      if (!frame.getAttribute('src')) frame.setAttribute('src', standIn());
      $('#phone').hidden = false;
      document.body.classList.add('phone-open');
      phoneWatch();
    };
    if (saved.whatsapp === 'mock') { open(); return; }
    notice('Switching the WhatsApp channel to the test phone...');
    call('whatsapp/settings', { mode: 'mock' }).then(function () {
      notice('');
      open();
      return call('whatsapp/status').then(showWhatsApp);
    }, function (error) { notice(error.message, true); });
  }

  function closePhone() {
    $('#phone').hidden = true;
    document.body.classList.remove('phone-open');
    clearTimeout(phoneTimer);
  }

  $('#hero-phone').addEventListener('click', openPhone);
  $('#phone-close').addEventListener('click', closePhone);
  $('#hero-tour').addEventListener('click', function () { $('#tour-start').click(); });


  // ?tour=1 starts the tour once the page has its figures, for the README and the video to link to
  load().then(function () {
    if (/[?&]tour=1(&|$)/.test(location.search)) startTour();
  });
}());
