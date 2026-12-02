import {createHash, randomBytes, randomInt, timingSafeEqual} from "node:crypto";

export const OTP_LENGTH = 6;
export const OTP_TTL_MS = 5 * 60 * 1000;
export const OTP_RESEND_COOLDOWN_MS = 60 * 1000;
export const OTP_MAX_ATTEMPTS = 5;
export const OTP_VERIFIED_GRACE_MS = 15 * 60 * 1000;
export const PASSWORD_RESET_TOKEN_TTL_MS = 15 * 60 * 1000;
export const DEFAULT_WHATSAPP_OTP_MONTHLY_LIMIT = 1200;

export type OtpPurpose = "phone_verification" | "password_reset";

export interface NormalizedEgyptianPhone {
  /** International WhatsApp format without '+', e.g. `201012345678`. */
  waPhone: string;
  /** Local 11-digit Egyptian format stored in Firestore `users.phone_number`, e.g. `01012345678`. */
  localPhone: string;
}

export interface OtpStoredRecord {
  code_hash: string;
  attempts: number;
  max_attempts: number;
  last_sent_at_ms: number;
  expires_at_ms: number;
  purpose?: OtpPurpose;
  verified?: boolean;
  consuming?: boolean;
}

export type OtpSendEligibility =
  | {allowed: true; waitSeconds: 0}
  | {allowed: false; waitSeconds: number};

export type OtpVerificationEvaluation =
  | {status: "valid"}
  | {status: "missing"}
  | {status: "purpose_mismatch"}
  | {status: "expired"}
  | {status: "too_many_attempts"}
  | {status: "invalid_code"; nextAttempts: number; remainingAttempts: number};

/**
 * Normalizes Egyptian mobile numbers into both WhatsApp Cloud API format
 * (`2010xxxxxxxx`) and local Firestore format (`010xxxxxxxx`).
 *
 * Accepts:
 * - `01012345678` (11 digits, starts with `01[0125]`)
 * - `+201012345678` / `201012345678` / `00201012345678`
 * - Inputs containing spaces, hyphens, or parentheses.
 *
 * @param {unknown} rawPhone Raw user input.
 * @return {NormalizedEgyptianPhone | null} Normalized pair or null if invalid.
 */
export function normalizeWhatsAppEgyptianPhone(
  rawPhone: unknown,
): NormalizedEgyptianPhone | null {
  if (typeof rawPhone !== "string") return null;
  let digits = rawPhone.trim().replace(/[^\d+]/g, "");
  if (!digits) return null;

  if (digits.startsWith("+")) {
    digits = digits.slice(1);
  }
  if (digits.startsWith("00")) {
    digits = digits.slice(2);
  }

  let localPhone: string;
  if (/^01[0125]\d{8}$/.test(digits)) {
    localPhone = digits;
  } else if (/^201[0125]\d{8}$/.test(digits)) {
    localPhone = `0${digits.slice(2)}`;
  } else if (/^1[0125]\d{8}$/.test(digits)) {
    localPhone = `0${digits}`;
  } else {
    return null;
  }

  return {
    localPhone,
    waPhone: `2${localPhone}`,
  };
}

/**
 * Generates a cryptographically random 6-digit OTP string (`100000`–`999999` or padded `000000`–`999999`).
 * @return {string} 6-digit numeric OTP code.
 */
export function generateOtpCode(): string {
  return String(randomInt(0, 10 ** OTP_LENGTH)).padStart(OTP_LENGTH, "0");
}

/**
 * Validates that a supplied OTP candidate is exactly 6 ASCII digits.
 * @param {unknown} rawCode Candidate code from client.
 * @return {string | null} Trimmed 6-digit code or null.
 */
export function normalizeOtpCodeInput(rawCode: unknown): string | null {
  if (typeof rawCode !== "string") return null;
  const trimmed = rawCode.trim();
  return /^\d{6}$/.test(trimmed) ? trimmed : null;
}

/**
 * Computes a salted SHA-256 hex digest of an OTP scoped to the normalized WhatsApp phone.
 * @param {string} waPhone Normalized `201xxxxxxxxx` phone number.
 * @param {string} code 6-digit OTP code.
 * @return {string} Lowercase SHA-256 hex digest.
 */
export function hashOtpCode(waPhone: string, code: string): string {
  return createHash("sha256")
    .update(`${waPhone}:${code}`, "utf8")
    .digest("hex");
}

/**
 * Compares a plaintext OTP code against a stored SHA-256 digest in constant time.
 * @param {string} waPhone Normalized `201xxxxxxxxx` phone number.
 * @param {string} candidateCode 6-digit OTP code from user.
 * @param {string} storedHash Stored SHA-256 hex digest.
 * @return {boolean} True when digests match.
 */
export function verifyOtpHash(
  waPhone: string,
  candidateCode: string,
  storedHash: string,
): boolean {
  if (!/^[0-9a-f]{64}$/i.test(storedHash)) return false;
  const actualBuf = Buffer.from(hashOtpCode(waPhone, candidateCode), "hex");
  const expectedBuf = Buffer.from(storedHash.toLowerCase(), "hex");
  if (actualBuf.length !== expectedBuf.length) return false;
  return timingSafeEqual(actualBuf, expectedBuf);
}

/**
 * Enforces the 60-second resend cooldown for a phone's OTP record.
 * @param {OtpStoredRecord | null} existing Existing OTP document if any.
 * @param {number} nowMs Current epoch timestamp in milliseconds.
 * @param {number} cooldownMs Cooldown duration (defaults to 60s).
 * @return {OtpSendEligibility} Eligibility decision with remaining wait seconds.
 */
export function evaluateOtpSendEligibility(
  existing: Pick<OtpStoredRecord, "last_sent_at_ms"> | null | undefined,
  nowMs: number,
  cooldownMs: number = OTP_RESEND_COOLDOWN_MS,
): OtpSendEligibility {
  const lastSentMs = existing?.last_sent_at_ms ?? 0;
  const elapsed = nowMs - lastSentMs;
  if (lastSentMs > 0 && elapsed < cooldownMs) {
    const waitSeconds = Math.max(1, Math.ceil((cooldownMs - elapsed) / 1000));
    return {allowed: false, waitSeconds};
  }
  return {allowed: true, waitSeconds: 0};
}

/**
 * Evaluates an OTP verification attempt against expiry, purpose isolation,
 * attempt limit, and SHA-256 hash.
 * @param {OtpStoredRecord | null | undefined} record Stored OTP document.
 * @param {string} waPhone Normalized `201xxxxxxxxx` phone number.
 * @param {string} candidateCode Validated 6-digit code input.
 * @param {number} nowMs Current epoch timestamp in milliseconds.
 * @param {OtpPurpose | undefined} expectedPurpose Optional required OTP purpose.
 * @return {OtpVerificationEvaluation} Evaluation outcome.
 */
export function evaluateOtpAttempt(
  record: OtpStoredRecord | null | undefined,
  waPhone: string,
  candidateCode: string,
  nowMs: number,
  expectedPurpose?: OtpPurpose,
): OtpVerificationEvaluation {
  if (!record || record.consuming === true) return {status: "missing"};
  if (expectedPurpose) {
    const actualPurpose = record.purpose ?? "phone_verification";
    if (actualPurpose !== expectedPurpose) {
      return {status: "purpose_mismatch"};
    }
  }
  if (!Number.isFinite(record.expires_at_ms) || record.expires_at_ms <= nowMs) {
    return {status: "expired"};
  }
  const maxAttempts =
    typeof record.max_attempts === "number" && record.max_attempts > 0 ?
      record.max_attempts :
      OTP_MAX_ATTEMPTS;
  const attempts =
    typeof record.attempts === "number" && record.attempts >= 0 ?
      record.attempts :
      0;
  if (attempts >= maxAttempts) {
    return {status: "too_many_attempts"};
  }
  if (verifyOtpHash(waPhone, candidateCode, record.code_hash)) {
    return {status: "valid"};
  }
  const nextAttempts = attempts + 1;
  return {
    status: "invalid_code",
    nextAttempts,
    remainingAttempts: Math.max(0, maxAttempts - nextAttempts),
  };
}

/**
 * Validates the new password supplied for WhatsApp OTP self-service reset.
 * Enforces minimum 6 characters (Firebase Auth floor) and max 128 characters.
 * @param {unknown} rawPassword Candidate new password.
 * @return {string | null} Validated password string or null if invalid.
 */
export function validateResetPasswordInput(rawPassword: unknown): string | null {
  if (typeof rawPassword !== "string") return null;
  if (rawPassword.length < 6 || rawPassword.length > 128) return null;
  return rawPassword;
}

/**
 * Returns true when an account role is eligible for self-service WhatsApp OTP
 * password reset (students only; never doctor/admin staff accounts).
 * @param {unknown} role Stored `users/{uid}.role` value.
 * @return {boolean} Eligibility decision.
 */
export function isStudentResetEligibleRole(role: unknown): boolean {
  return role === "student" || role === "new_student";
}

/**
 * Builds the Meta Graph API template payload for sending an authentication OTP.
 * @param {string} waPhone Recipient phone in `201xxxxxxxxx` format.
 * @param {string} otpCode 6-digit OTP code.
 * @param {string} templateName Meta template name (e.g. `student_otp`).
 * @param {string} languageCode Meta template locale (default `en_US`).
 * @return {Record<string, unknown>} JSON body for Graph API `/messages`.
 */
export function buildWhatsAppTemplateOtpPayload(
  waPhone: string,
  otpCode: string,
  templateName: string = "student_otp",
  languageCode: string = "en_US",
): Record<string, unknown> {
  return {
    messaging_product: "whatsapp",
    recipient_type: "individual",
    to: waPhone,
    type: "template",
    template: {
      name: templateName,
      language: {code: languageCode},
      components: [
        {
          type: "body",
          parameters: [
            {
              type: "text",
              text: otpCode,
            },
          ],
        },
        {
          type: "button",
          sub_type: "url",
          index: "0",
          parameters: [
            {
              type: "text",
              text: otpCode,
            },
          ],
        },
      ],
    },
  };
}

/**
 * Builds the direct WhatsApp text fallback payload (usable in sandbox / open 24h windows
 * when custom authentication templates are not yet approved on a test WABA).
 * @param {string} waPhone Recipient phone in `201xxxxxxxxx` format.
 * @param {string} otpCode 6-digit OTP code.
 * @return {Record<string, unknown>} JSON body for Graph API `/messages`.
 */
export function buildWhatsAppTextOtpPayload(
  waPhone: string,
  otpCode: string,
): Record<string, unknown> {
  return {
    messaging_product: "whatsapp",
    recipient_type: "individual",
    to: waPhone,
    type: "text",
    text: {
      preview_url: false,
      body:
        `منصة د. طارق العربي\n` +
        `كود التحقق الخاص بك هو: *${otpCode}*\n` +
        `صالح لمدة 5 دقائق. لا تشارك هذا الكود مع أي شخص.\n\n` +
        `Dr. Tarek Platform verification code: ${otpCode} (valid for 5 minutes).`,
    },
  };
}

/**
 * Determines whether a Meta template error should automatically fall back
 * to a direct text OTP message (e.g. template unapproved/missing in Sandbox),
 * while refusing to fall back on invalid/expired access tokens (401 / 190).
 * @param {number} status HTTP status returned by Graph API.
 * @param {number | undefined} errorCode Meta Graph error code.
 * @return {boolean} True when text fallback should be attempted.
 */
export function shouldFallbackFromTemplateToText(
  status: number,
  errorCode: number | undefined,
): boolean {
  if (status === 401 || errorCode === 190) return false;
  if (errorCode === 131030) return false; // Recipient phone not in allowed test list
  return true;
}

// ---------------------------------------------------------------------------
// Monthly Usage Cap (~$5/mo default = 1200 messages)
// ---------------------------------------------------------------------------

/**
 * Formats the monthly Firestore usage document ID in UTC (`whatsapp_otp_YYYY_MM`).
 * @param {number} nowMs Current epoch timestamp in milliseconds.
 * @return {string} Document ID such as `whatsapp_otp_2026_12`.
 */
export function formatUsageMonthDocId(nowMs: number): string {
  const date = new Date(nowMs);
  const year = date.getUTCFullYear();
  const month = String(date.getUTCMonth() + 1).padStart(2, "0");
  return `whatsapp_otp_${year}_${month}`;
}

/**
 * Resolves the active monthly WhatsApp OTP cap from `system_config/whatsapp_otp`.
 * Falls back to `DEFAULT_WHATSAPP_OTP_MONTHLY_LIMIT` (1200) if absent or invalid.
 * @param {Record<string, unknown> | null | undefined} configData Firestore doc data.
 * @return {number} Positive integer monthly message cap.
 */
export function resolveWhatsAppMonthlyLimit(
  configData: Record<string, unknown> | null | undefined,
): number {
  const raw = configData?.monthly_limit;
  if (typeof raw === "number" && Number.isFinite(raw) && Math.floor(raw) >= 1) {
    return Math.floor(raw);
  }
  return DEFAULT_WHATSAPP_OTP_MONTHLY_LIMIT;
}

/**
 * Evaluates whether sending another WhatsApp OTP stays within the monthly cap.
 * @param {unknown} rawSentCount Current `sent_count` from `system_usage/whatsapp_otp_YYYY_MM`.
 * @param {number} monthlyLimit Active monthly limit.
 * @return {{allowed: boolean, sentCount: number, monthlyLimit: number}} Quota status.
 */
export function evaluateMonthlyUsageQuota(
  rawSentCount: unknown,
  monthlyLimit: number,
): {allowed: boolean; sentCount: number; monthlyLimit: number} {
  const sentCount =
    typeof rawSentCount === "number" &&
    Number.isFinite(rawSentCount) &&
    rawSentCount >= 0 ?
      Math.floor(rawSentCount) :
      0;
  return {
    allowed: sentCount < monthlyLimit,
    sentCount,
    monthlyLimit,
  };
}

// ---------------------------------------------------------------------------
// Short-lived Password Reset Tokens (`password_reset_tokens/{uid}`)
// ---------------------------------------------------------------------------

export interface PasswordResetTokenRecord {
  token_hash: string;
  phone_local?: string;
  expires_at_ms: number;
  consuming?: boolean;
}

export type PasswordResetTokenEvaluation =
  | {status: "valid"}
  | {status: "missing"}
  | {status: "expired"}
  | {status: "invalid_token"};

/**
 * Generates a cryptographically strong 256-bit hex reset token (64 hex chars).
 * @return {string} Random 64-char hex token.
 */
export function generatePasswordResetToken(): string {
  return randomBytes(32).toString("hex");
}

/**
 * Validates that a supplied reset token is a 64-character hex string.
 * @param {unknown} rawToken Candidate reset token from client.
 * @return {string | null} Normalized lowercase hex token or null.
 */
export function normalizeResetTokenInput(rawToken: unknown): string | null {
  if (typeof rawToken !== "string") return null;
  const trimmed = rawToken.trim().toLowerCase();
  return /^[0-9a-f]{64}$/.test(trimmed) ? trimmed : null;
}

/**
 * Computes a SHA-256 hex digest of a reset token scoped to the student's `uid`.
 * @param {string} uid Student user ID.
 * @param {string} token Plaintext 64-char hex reset token.
 * @return {string} Lowercase SHA-256 hex digest.
 */
export function hashResetToken(uid: string, token: string): string {
  return createHash("sha256")
    .update(`${uid}:${token.toLowerCase()}`, "utf8")
    .digest("hex");
}

/**
 * Compares a plaintext reset token against its stored SHA-256 digest in constant time.
 * @param {string} uid Student user ID.
 * @param {string} candidateToken Validated 64-char hex token.
 * @param {string} storedHash Stored SHA-256 hex digest.
 * @return {boolean} True when digests match.
 */
export function verifyResetTokenHash(
  uid: string,
  candidateToken: string,
  storedHash: string,
): boolean {
  if (!/^[0-9a-f]{64}$/i.test(storedHash)) return false;
  const actualBuf = Buffer.from(hashResetToken(uid, candidateToken), "hex");
  const expectedBuf = Buffer.from(storedHash.toLowerCase(), "hex");
  if (actualBuf.length !== expectedBuf.length) return false;
  return timingSafeEqual(actualBuf, expectedBuf);
}

/**
 * Evaluates a stored `password_reset_tokens/{uid}` record against expiry,
 * single-use lock, phone match, and constant-time SHA-256 hash comparison.
 * @param {PasswordResetTokenRecord | null | undefined} record Stored token doc.
 * @param {string} uid Student user ID.
 * @param {string} expectedLocalPhone Normalized local Egyptian phone (`01...`).
 * @param {string} candidateToken Validated 64-char hex token.
 * @param {number} nowMs Current epoch timestamp in milliseconds.
 * @return {PasswordResetTokenEvaluation} Evaluation outcome.
 */
export function evaluatePasswordResetToken(
  record: PasswordResetTokenRecord | null | undefined,
  uid: string,
  expectedLocalPhone: string,
  candidateToken: string,
  nowMs: number,
): PasswordResetTokenEvaluation {
  if (!record || record.consuming === true) return {status: "missing"};
  if (!Number.isFinite(record.expires_at_ms) || record.expires_at_ms <= nowMs) {
    return {status: "expired"};
  }
  if (record.phone_local && record.phone_local !== expectedLocalPhone) {
    return {status: "invalid_token"};
  }
  if (!verifyResetTokenHash(uid, candidateToken, record.token_hash)) {
    return {status: "invalid_token"};
  }
  return {status: "valid"};
}
