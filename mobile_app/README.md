# SafeSignal Mobile App (`mobile_app`)

Flutter campus safety mobile client featuring:
- **Opt-In AI Audio Guard Mode (`D-01`)**: User-initiated distress detection running 100% on-device (`16 kHz` TFLite model inside phone RAM).
- **Wearable Badge Integration**: Paired ESP32-C3 hardware SOS button remains always ready even when Guard Mode is off.
- **Confirmed vs. Unconfirmed Escalation (`D-02`)**: Unanswered 15s AI distress prompts notify trusted contacts only as `unconfirmed`; explicit SOS triggers alert contacts and campus security desk.
- **DPDP Act 2023 Privacy**: Plain-language bystander audio notice, adult (`18+`) pilot verification, and revocable consent ledger (`D-04` / `N-02` / `N-04`).
