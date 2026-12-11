// Swagger UI, served from this application. The spec comes from the app too, so the page works offline.
window.onload = function () {
  window.ui = SwaggerUIBundle({
    url: 'openapi.yaml',
    dom_id: '#swagger-ui',
    deepLinking: false,
    presets: [SwaggerUIBundle.presets.apis]
  });
};
