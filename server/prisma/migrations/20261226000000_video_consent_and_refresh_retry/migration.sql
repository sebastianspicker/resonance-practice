ALTER TABLE "RefreshToken" ADD COLUMN "replacedById" TEXT;

ALTER TABLE "Artifact" ADD COLUMN "consentConfirmedAt" TIMESTAMP(3);

-- Until now the confirmation was stored once per entry.
UPDATE "Artifact" AS artifact
SET "consentConfirmedAt" = entry."consentConfirmedAt"
FROM "PracticeEntry" AS entry
WHERE artifact."entryId" = entry."id" AND artifact."type" = 'video';
