# AWS IoT Core Setup (`cloud/`) — Member 3

This project uses **only AWS IoT Core** on the AWS side (no Lambda, no DynamoDB, no API Gateway).

## Checklist in AWS IoT Core Console (`us-west-2`)

> Names below are placeholders. Pick your Thing name once and use the same
> value in `codebase/secrets.h` (`THING_NAME`), the app (`--dart-define=THING_NAME=...`)
> and `iot_core/app_policy.json`.

1. **No echo rules on the device topics:**
   - Make sure no **Message routing → Rule** republishes `devices/<YOUR_THING_NAME>/data` to `.../commands`.
   - An echo rule would interfere with the 10-second auto-relock and app commands.

2. **Create the Thing + ESP32 Policy:**
   - Create a Thing named `<YOUR_THING_NAME>` with its own certificate.
   - Ensure the ESP32 policy allows `iot:Connect`, `iot:Publish`, `iot:RetainPublish`, `iot:Subscribe`, and `iot:Receive` on `devices/<YOUR_THING_NAME>/*`.
   - `iot:RetainPublish` is required if the ESP32 publishes retained status to `/data`.

3. **Create a Second Certificate for the Flutter App:**
   - Go to **Security → Certificates → Create certificate** (Auto-generate new certificate).
   - Download:
     - Device certificate (`app-certificate.pem.crt`)
     - Private key (`app-private.pem.key`)
     - `AmazonRootCA1.pem` (already in `codebase/src/certificates/AmazonRootCA1.pem`)
   - Activate the certificate, attach a new policy using `iot_core/app_policy.json` (replace `<YOUR_AWS_ACCOUNT_ID>`, `<YOUR_THING_NAME>`, `<YOUR_APP_CLIENT_ID>`), and place the files into `app/assets/certs/`.
   - *(Note: `app/assets/certs/*.pem` and `*.pem.key` / `*.pem.crt` are gitignored.)*
