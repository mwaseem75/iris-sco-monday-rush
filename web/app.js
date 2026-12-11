// The Monday screen. Every figure comes from the API; this file only lays them out.
(function () {
  'use strict';

  var TOP = 5;
  var SNOOZE_DAYS = 3;
  var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  var saved = {};
  var showAll = false;
  var lastActions = null;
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
    children.forEach(function (child) { node.appendChild(child); });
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

  function showPlanCards(plan) {
    var totals = plan.totals;
    card('#card-baskets', percent(totals.buildablePct),
      count(totals.buildableBaskets) + ' of ' + count(totals.plannedBaskets) + ' planned, ' + count(totals.shortfallBaskets) + ' short');
    card('#card-risk', money(totals.revenueAtRisk), latenessText(plan.supplierLatenessEffect, plan.mode),
      totals.revenueAtRisk > 0 ? 'risk' : '');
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

  function actionItem(action) {
    var tone = action.severity === 1 ? 'risk' : action.severity === 2 ? 'watch' : 'count';
    var reason = readable(action.why);
    var why = el('p', { class: 'why', title: reason, tabindex: '0' }, reason);
    var item = el('li', {},
      el('p', { class: 'name' }, el('span', { class: 'tag ' + tone }, 'Priority ' + action.severity), action.title),
      why,
      el('div', { class: 'row' },
        el('span', { class: 'meta' }, action.suggestedOwner + ', due ' + day(action.dueDate) + ', ' + money(action.moneyAtStake) + ' at stake'),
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

  function doneItem(action) {
    var decision = action.decision;
    var state = decision.state === 'snoozed' ? 'snoozed until ' + day(decision.until) : decision.state;
    return el('li', {}, el('span', {}, action.title + ' (' + state + ')'), button('Undo', action, 'reset', 'Undo'));
  }

  function showActions(data) {
    lastActions = data;
    var byId = {};
    data.actions.forEach(function (action) { byId[action.id] = action; });
    var waiting = data.decisionOrder.map(function (id) { return byId[id]; });
    var shown = showAll ? waiting : waiting.slice(0, TOP);

    $('#open-count').textContent = '(' + waiting.length + ' open)';
    fill($('#todo'), shown.length ? shown.map(actionItem) : [el('li', { class: 'empty' }, 'Nothing is waiting on you.')]);

    var more = $('#more');
    more.hidden = waiting.length <= TOP;
    more.textContent = showAll ? 'Show the top ' + TOP + ' only' : 'Show all ' + waiting.length;

    var approved = data.actions.filter(function (action) { return action.decision.state === 'approved'; });
    $('#approved-count').textContent = '(' + approved.length + ')';
    fill($('#approved'), approved.length ? approved.map(doneItem) : [el('li', { class: 'empty' }, 'None yet.')]);

    $('#aside-count').textContent = '(' + data.hidden.length + ')';
    fill($('#aside'), data.hidden.length ? data.hidden.map(doneItem) : [el('li', { class: 'empty' }, 'None.')]);
  }

  function loadActions() {
    return call('actions').then(showActions);
  }

  /* quality holds */

  function signed(value) {
    return (value > 0 ? '+' : value < 0 ? '-' : '') + count(Math.abs(value));
  }

  function showHolds(data) {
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
    fill($('#expiring tbody'), data.lots.map(function (lot) {
      return el('tr', { class: lot.held ? 'held' : '' },
        el('td', { title: lot.uid }, lot.uid.slice(0, 8)),
        el('td', { title: lot.part, 'data-label': 'Part' }, lot.partName),
        el('td', { class: 'num', 'data-label': 'Units' }, count(lot.quantity)),
        el('td', { class: 'num', 'data-label': 'Expires' }, day(lot.expirationDate)),
        el('td', {}, holdButton(lot)));
    }));
  }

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

  function showWhatsApp(status) {
    $('#wa-mode').value = status.mode;
    saved.whatsapp = status.mode;
    $('#wa-send').disabled = status.mode === 'off';
    $('#wa-time').textContent = status.briefingTime
      ? 'Daily briefing at ' + status.briefingTime + ' UTC (the server clock, not Sam\'s local time).'
      : 'No daily briefing is scheduled. Its time is set in UTC, not in Sam\'s local time.';
    var link = $('#wa-mock');
    link.hidden = status.mode !== 'mock';
    // the stand-in listens on this machine only, on its default port
    link.href = 'http://localhost:8089/';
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

    return Promise.all([plan, summary, suppliers, actions, weather, holds, expiring, slack, whatsapp]).then(function () {
      if (mine === loadNumber) $('#refreshed').textContent = 'refreshed ' + new Date().toLocaleTimeString();
    }, function () {
      if (mine === loadNumber) $('#refreshed').textContent = 'some parts did not load';
    });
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
    change('Saving. A new date or day limit rebuilds the cubes, which can take a minute.', function () {
      // weather first, so a new date is polled in the mode just chosen
      var first = weather === saved.weather ? Promise.resolve() : call('weather/mode', { mode: weather });
      return first.then(function () {
        return Object.keys(changed).length ? call('settings', changed) : null;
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

  load();
}());
