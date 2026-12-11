// Fills the table from /monday-rush/selfcheck.json. A failing check shows its fix hint.
(function () {
  function cell(text, className) {
    var td = document.createElement('td');
    td.textContent = text;
    if (className) td.className = className;
    return td;
  }

  fetch('selfcheck.json', { headers: { Accept: 'application/json' } })
    .then(function (reply) {
      if (!reply.ok) throw new Error('HTTP ' + reply.status);
      return reply.json();
    })
    .then(function (report) {
      var body = document.querySelector('#checks tbody');
      report.checks.forEach(function (check) {
        var row = document.createElement('tr');
        row.appendChild(cell(check.name));
        row.appendChild(cell(check.result === 'pass' ? 'pass' : 'FAIL', check.result === 'pass' ? '' : 'risk'));
        row.appendChild(cell(check.detail + (check.fix ? ' Fix: ' + check.fix : '')));
        body.appendChild(row);
      });
      document.getElementById('summary').textContent = report.passed + ' of ' + report.checks.length +
        ' checks pass, in ' + report.seconds + ' s';
    })
    .catch(function (error) {
      document.getElementById('summary').textContent = 'The self-check did not answer: ' + error.message;
    });
}());
