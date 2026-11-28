# AWS IoT Core Setup (`cloud/`) — Member 3

This project uses **only AWS IoT Core** on the AWS side (no Lambda, no DynamoDB, no API Gateway).

## Checklist in AWS IoT Core Console (`us-west-2`)

1. **Disable the Old Wokwi Echo Rule:**
   - Open **Message routing → Rules → `BEC039_Capstone_Rule01_Alsonado`** and **Disable** (or delete) it.
   - Leaving it active will echo `/data` back to `/commands` and interfere with 10-second auto-relock and app commands.

2. **Verify ESP32 Policy (`BEC039-Capstone-Policy-Alsonado`):**
   - Ensure the ESP32 policy allows `iot:Connect`, `iot:Publish`, `iot:RetainPublish`, `iot:Subscribe`, and `iot:Receive` on `devices/BEC039-Capstone-Thing-Alsonado/*`.
   - `iot:RetainPublish` is required if the ESP32 publishes retained status to `/data`.

3. **Create a Second Certificate for the Flutter App:**
   - Go to **Security → Certificates → Create certificate** (Auto-generate new certificate).
   - Download:
     - Device certificate (`app-certificate.pem.crt`)
     - Private key (`app-private.pem.key`)
     - `AmazonRootCA1.pem` (already in `codebase/src/certificates/AmazonRootCA1.pem`)
   - Activate the certificate, attach a new policy using `iot_core/app_policy.json` (replace `<YOUR_AWS_ACCOUNT_ID>`), and place the files into `app/assets/certs/`.
   - *(Note: `app/assets/certs/*.pem` and `*.pem.key` / `*.pem.crt` are gitignored.)*
