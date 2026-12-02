/**
 * Pure unit tests for WhatsApp Cloud API OTP phone normalization,
 * generation/SHA-256 hashing, rate limiting, and attempt verification.
 */
const assert = require("node:assert/strict");
const {
  DEFAULT_WHATSAPP_OTP_MONTHLY_LIMIT,
  OTP_MAX_ATTEMPTS,
  OTP_RESEND_COOLDOWN_MS,
  OTP_TTL_MS,
  PASSWORD_RESET_TOKEN_TTL_MS,
  buildWhatsAppTemplateOtpPayload,
  buildWhatsAppTextOtpPayload,
  evaluateMonthlyUsageQuota,
  evaluateOtpAttempt,
  evaluateOtpSendEligibility,
  evaluatePasswordResetToken,
  formatUsageMonthDocId,
  generateOtpCode,
  generatePasswordResetToken,
  hashOtpCode,
  hashResetToken,
  isStudentResetEligibleRole,
  normalizeOtpCodeInput,
  normalizeResetTokenInput,
  normalizeWhatsAppEgyptianPhone,
  resolveWhatsAppMonthlyLimit,
  shouldFallbackFromTemplateToText,
  validateResetPasswordInput,
  verifyOtpHash,
  verifyResetTokenHash,
} = require("../lib/whatsapp_otp.js");

// 1. Egyptian phone normalization to WhatsApp (`201...`) and local (`01...`) formats.
assert.deepEqual(normalizeWhatsAppEgyptianPhone("01012345678"), {
  localPhone: "01012345678",
  waPhone: "201012345678",
});
assert.deepEqual(normalizeWhatsAppEgyptianPhone(" +20 111-580-0180 "), {
  localPhone: "01115800180",
  waPhone: "201115800180",
});
assert.deepEqual(normalizeWhatsAppEgyptianPhone("201234567890"), {
  localPhone: "01234567890",
  waPhone: "201234567890",
});
assert.deepEqual(normalizeWhatsAppEgyptianPhone("00201555555555"), {
  localPhone: "01555555555",
  waPhone: "201555555555",
});
assert.deepEqual(normalizeWhatsAppEgyptianPhone("1115800180"), {
  localPhone: "01115800180",
  waPhone: "201115800180",
});

// Invalid numbers must return null.
assert.equal(normalizeWhatsAppEgyptianPhone("01312345678"), null);
assert.equal(normalizeWhatsAppEgyptianPhone("01012345"), null);
assert.equal(normalizeWhatsAppEgyptianPhone("+14155552671"), null);
assert.equal(normalizeWhatsAppEgyptianPhone(""), null);
assert.equal(normalizeWhatsAppEgyptianPhone(null), null);

// 2. OTP generation & input validation.
const generatedCodes = new Set();
for (let i = 0; i < 20; i++) {
  const code = generateOtpCode();
  assert.match(code, /^\d{6}$/);
  generatedCodes.add(code);
}
assert.ok(generatedCodes.size > 1, "Generated OTP codes must vary");
assert.equal(normalizeOtpCodeInput(" 572960 "), "572960");
assert.equal(normalizeOtpCodeInput("12345"), null);
assert.equal(normalizeOtpCodeInput("12a456"), null);

// 3. SHA-256 hashing scoped by normalized WhatsApp phone.
const waPhone = "201115800180";
const hash = hashOtpCode(waPhone, "482910");
assert.match(hash, /^[0-9a-f]{64}$/);
assert.notEqual(hash, "482910");
assert.equal(verifyOtpHash(waPhone, "482910", hash), true);
assert.equal(verifyOtpHash(waPhone, "482911", hash), false);
assert.equal(verifyOtpHash("201000000000", "482910", hash), false);
assert.equal(verifyOtpHash(waPhone, "482910", "not-hex"), false);

// 4. Resend rate limiting (60s cooldown).
const now = 1_700_000_000_000;
assert.deepEqual(evaluateOtpSendEligibility(null, now), {
  allowed: true,
  waitSeconds: 0,
});
assert.deepEqual(
  evaluateOtpSendEligibility({last_sent_at_ms: now - 15_500}, now),
  {allowed: false, waitSeconds: 45},
);
assert.deepEqual(
  evaluateOtpSendEligibility(
    {last_sent_at_ms: now - OTP_RESEND_COOLDOWN_MS},
    now,
  ),
  {allowed: true, waitSeconds: 0},
);

// 5. Verification attempts, expiry, and lockout (5 max attempts, 5 min TTL).
const validRecord = {
  code_hash: hash,
  attempts: 0,
  max_attempts: OTP_MAX_ATTEMPTS,
  last_sent_at_ms: now - 10_000,
  expires_at_ms: now + OTP_TTL_MS,
};

assert.deepEqual(evaluateOtpAttempt(null, waPhone, "482910", now), {
  status: "missing",
});
assert.deepEqual(evaluateOtpAttempt(validRecord, waPhone, "482910", now), {
  status: "valid",
});
assert.deepEqual(evaluateOtpAttempt(validRecord, waPhone, "000000", now), {
  status: "invalid_code",
  nextAttempts: 1,
  remainingAttempts: 4,
});
assert.deepEqual(
  evaluateOtpAttempt(
    {...validRecord, attempts: OTP_MAX_ATTEMPTS},
    waPhone,
    "482910",
    now,
  ),
  {status: "too_many_attempts"},
);
assert.deepEqual(
  evaluateOtpAttempt(validRecord, waPhone, "482910", validRecord.expires_at_ms),
  {status: "expired"},
);

// 6. Meta Graph API payload structure checks.
const templatePayload = buildWhatsAppTemplateOtpPayload(
  waPhone,
  "482910",
  "student_otp",
  "en_US",
);
assert.equal(templatePayload.messaging_product, "whatsapp");
assert.equal(templatePayload.to, waPhone);
assert.equal(templatePayload.type, "template");
assert.equal(templatePayload.template.name, "student_otp");

const textPayload = buildWhatsAppTextOtpPayload(waPhone, "482910");
assert.equal(textPayload.type, "text");
assert.equal(textPayload.to, waPhone);
assert.ok(textPayload.text.body.includes("482910"));

// 7. Password reset purpose isolation, password strength, and student-only role guard.
const resetRecord = {
  ...validRecord,
  purpose: "password_reset",
};
assert.deepEqual(
  evaluateOtpAttempt(resetRecord, waPhone, "482910", now, "password_reset"),
  {status: "valid"},
);
// Cross-purpose replay must be blocked:
assert.deepEqual(
  evaluateOtpAttempt(resetRecord, waPhone, "482910", now, "phone_verification"),
  {status: "purpose_mismatch"},
);
assert.deepEqual(
  evaluateOtpAttempt(validRecord, waPhone, "482910", now, "password_reset"),
  {status: "purpose_mismatch"},
);
// In-flight consuming OTP cannot be replayed concurrently:
assert.deepEqual(
  evaluateOtpAttempt({...resetRecord, consuming: true}, waPhone, "482910", now, "password_reset"),
  {status: "missing"},
);

assert.equal(validateResetPasswordInput("12345"), null);
assert.equal(validateResetPasswordInput("123456"), "123456");
assert.equal(validateResetPasswordInput("Abc12345!"), "Abc12345!");
assert.equal(validateResetPasswordInput(null), null);

assert.equal(isStudentResetEligibleRole("student"), true);
assert.equal(isStudentResetEligibleRole("new_student"), true);
assert.equal(isStudentResetEligibleRole("admin"), false);
assert.equal(isStudentResetEligibleRole("doctor"), false);

// 8. Template -> text fallback rules (auth/test-list errors do NOT fall back; template rejections do).
assert.equal(shouldFallbackFromTemplateToText(401, 190), false);
assert.equal(shouldFallbackFromTemplateToText(400, 131030), false);
assert.equal(shouldFallbackFromTemplateToText(404, 132001), true);
assert.equal(shouldFallbackFromTemplateToText(400, 132012), true);
assert.equal(shouldFallbackFromTemplateToText(400, 100), true);

// 9. Monthly usage cap (~$5/mo default = 1200 messages) & Firestore override.
assert.equal(DEFAULT_WHATSAPP_OTP_MONTHLY_LIMIT, 1200);
assert.equal(formatUsageMonthDocId(Date.UTC(2026, 11, 2, 18, 0, 0)), "whatsapp_otp_2026_12");
assert.equal(formatUsageMonthDocId(Date.UTC(2027, 0, 5, 0, 0, 0)), "whatsapp_otp_2027_01");
assert.equal(resolveWhatsAppMonthlyLimit(null), 1200);
assert.equal(resolveWhatsAppMonthlyLimit({monthly_limit: 0}), 1200);
assert.equal(resolveWhatsAppMonthlyLimit({monthly_limit: -50}), 1200);
assert.equal(resolveWhatsAppMonthlyLimit({monthly_limit: 2500}), 2500);

assert.deepEqual(evaluateMonthlyUsageQuota(undefined, 1200), {
  allowed: true,
  sentCount: 0,
  monthlyLimit: 1200,
});
assert.deepEqual(evaluateMonthlyUsageQuota(1199, 1200), {
  allowed: true,
  sentCount: 1199,
  monthlyLimit: 1200,
});
assert.deepEqual(evaluateMonthlyUsageQuota(1200, 1200), {
  allowed: false,
  sentCount: 1200,
  monthlyLimit: 1200,
});
assert.deepEqual(evaluateMonthlyUsageQuota(1250, 1200), {
  allowed: false,
  sentCount: 1250,
  monthlyLimit: 1200,
});

// 10. 3-step password reset flow: send -> verify (issues 15m resetToken) -> reset.
const uid = "student-uid-1";
const rawResetToken = generatePasswordResetToken();
assert.match(rawResetToken, /^[0-9a-f]{64}$/);
assert.equal(normalizeResetTokenInput(`  ${rawResetToken.toUpperCase()}  `), rawResetToken);
assert.equal(normalizeResetTokenInput("too-short"), null);

const resetTokenHash = hashResetToken(uid, rawResetToken);
assert.equal(verifyResetTokenHash(uid, rawResetToken, resetTokenHash), true);
assert.equal(verifyResetTokenHash("other-uid", rawResetToken, resetTokenHash), false);
assert.equal(verifyResetTokenHash(uid, "0".repeat(64), resetTokenHash), false);

const tokenRecord = {
  token_hash: resetTokenHash,
  phone_local: "01006541018",
  expires_at_ms: now + PASSWORD_RESET_TOKEN_TTL_MS,
  consuming: false,
};
assert.deepEqual(
  evaluatePasswordResetToken(tokenRecord, uid, "01006541018", rawResetToken, now),
  {status: "valid"},
);
assert.deepEqual(
  evaluatePasswordResetToken(tokenRecord, uid, "01006541018", "f".repeat(64), now),
  {status: "invalid_token"},
);
assert.deepEqual(
  evaluatePasswordResetToken(tokenRecord, uid, "01115800180", rawResetToken, now),
  {status: "invalid_token"},
);
assert.deepEqual(
  evaluatePasswordResetToken(
    {...tokenRecord, consuming: true},
    uid,
    "01006541018",
    rawResetToken,
    now,
  ),
  {status: "missing"},
);
assert.deepEqual(
  evaluatePasswordResetToken(
    tokenRecord,
    uid,
    "01006541018",
    rawResetToken,
    tokenRecord.expires_at_ms,
  ),
  {status: "expired"},
);

console.log("whatsapp_otp.test.js passed");
