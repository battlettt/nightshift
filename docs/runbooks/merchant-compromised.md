# Runbook: merchant flagged as compromised

**Alert:** `CardsharpMerchantCompromised` (info, routed to fraud operations, not engineering)

## What it means

The investigator found a merchant whose card-present customers go on to have fraud far more often than everyone else's, after explaining away merchants that only look guilty because they share customers with a worse one. This is the pattern a skimmer on a terminal leaves.

## What to do

1. Open the console's *Compromised merchants* panel (`http://localhost:30083`) or ask gRPC:
   ```
   grpcurl -plaintext localhost:9090 cardsharp.v1.Console/ListFlaggedMerchants
   ```
   It shows how many of the merchant's visitors were later defrauded, out of how many, and the lift over everyone else.
2. Fraud operations contacts the merchant to inspect their terminals.
3. Nothing needs to be done in the system: every scorer already raises scores for cards that were used there, and the flag clears itself if later evidence does not support it.
