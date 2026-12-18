/// The smallest production that uses the WhatsApp adapter classes and nothing else of this
/// repository: the operation sends, the service receives, and Echo answers with the words it got.
/// The settings point at the stand-in of tools/whatsapp-mock. For the real API change Server to
/// graph.facebook.com, Port to 443, UseHTTPS to 1, pick an SSL configuration, and use credentials
/// entries with your own phone number id, token, verify token and app secret.
Class Sample.WhatsApp.Production Extends Ens.Production
{

XData ProductionDefinition
{
<Production Name="Sample.WhatsApp.Production" LogGeneralTraceEvents="false">
  <Description>The WhatsApp adapter with an echo process</Description>
  <ActorPoolSize>1</ActorPoolSize>
  <Item Name="MondayRush.WhatsApp.Operation" Category="" ClassName="MondayRush.WhatsApp.Operation" PoolSize="1" Enabled="true" Foreground="false" Comment="Sends texts through the adapter" LogTraceEvents="false" Schedule="">
    <Setting Target="Adapter" Name="Server">whatsapp-mock</Setting>
    <Setting Target="Adapter" Name="Port">8080</Setting>
    <Setting Target="Adapter" Name="UseHTTPS">0</Setting>
    <Setting Target="Adapter" Name="CredentialsName">SampleWhatsApp</Setting>
  </Item>
  <Item Name="Sample.WhatsApp.Echo" Category="" ClassName="Sample.WhatsApp.Echo" PoolSize="1" Enabled="true" Foreground="false" Comment="Answers every message with the words it got" LogTraceEvents="false" Schedule="">
  </Item>
  <Item Name="MondayRush.WhatsApp.InboundService" Category="" ClassName="MondayRush.WhatsApp.InboundService" PoolSize="0" Enabled="true" Foreground="false" Comment="Gets the webhook calls from the web application" LogTraceEvents="false" Schedule="">
    <Setting Target="Host" Name="TargetConfigName">Sample.WhatsApp.Echo</Setting>
    <Setting Target="Host" Name="AllowedSenders">000000000001</Setting>
    <Setting Target="Host" Name="WebhookCredentials">SampleWhatsAppWebhook</Setting>
  </Item>
  <Item Name="Sample.WhatsApp.Sender" Category="" ClassName="Sample.WhatsApp.Sender" PoolSize="0" Enabled="true" Foreground="false" Comment="Sends one text, for trying the operation by hand" LogTraceEvents="false" Schedule="">
  </Item>
</Production>
}

}
