const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const VALID_ROLES = ['visitor', 'creator', 'admin'];
const PUBLIC_REGISTER_ROLES = ['visitor', 'creator'];
const PRIVILEGED_FIELDS = ['isAdmin', 'is_admin', 'permissions', 'roles'];

function createAuthError(statusCode, code, message, details = []) {
  const err = new Error(message);
  err.statusCode = statusCode;
  err.code = code;
  err.details = details;
  return err;
}

function normalizeEmail(email) {
  return typeof email === 'string' ? email.trim().toLowerCase() : '';
}

function validateRegisterPayload(body = {}) {
  for (const field of PRIVILEGED_FIELDS) {
    if (Object.prototype.hasOwnProperty.call(body, field) && body[field] !== undefined) {
      throw createAuthError(
        403,
        'ROLE_ASSIGNMENT_FORBIDDEN',
        'Public registration cannot assign privileged roles or permissions'
      );
    }
  }

  let role = 'visitor';
  if (body.role !== undefined) {
    if (typeof body.role !== 'string') {
      throw createAuthError(400, 'VALIDATION_ERROR', 'Role must be a string (visitor or creator)');
    }
    const normalizedRole = body.role.trim().toLowerCase();
    if (normalizedRole === 'admin') {
      throw createAuthError(
        403,
        'ROLE_ASSIGNMENT_FORBIDDEN',
        'Public registration cannot assign admin privileges'
      );
    }
    if (!PUBLIC_REGISTER_ROLES.includes(normalizedRole)) {
      throw createAuthError(
        400,
        'VALIDATION_ERROR',
        `Role must be one of: ${PUBLIC_REGISTER_ROLES.join(', ')}`
      );
    }
    role = normalizedRole;
  }

  const name = typeof body.name === 'string' ? body.name.trim() : '';
  const email = normalizeEmail(body.email);
  const password = typeof body.password === 'string' ? body.password : '';
  const details = [];

  if (name.length < 2) {
    details.push({ field: 'name', message: 'Name must be at least 2 characters long' });
  }
  if (!EMAIL_REGEX.test(email)) {
    details.push({ field: 'email', message: 'A valid email address is required' });
  }
  if (password.length < 8) {
    details.push({ field: 'password', message: 'Password must be at least 8 characters long' });
  } else if (!/[A-Za-z]/.test(password) || !/\d/.test(password)) {
    details.push({
      field: 'password',
      message: 'Password must contain at least one letter and one number'
    });
  }

  if (details.length > 0) {
    throw createAuthError(400, 'VALIDATION_ERROR', 'Invalid registration payload', details);
  }

  return { name, email, password, role };
}

function validateLoginPayload(body = {}) {
  const email = normalizeEmail(body.email);
  const password = typeof body.password === 'string' ? body.password : '';
  const details = [];

  if (!EMAIL_REGEX.test(email)) {
    details.push({ field: 'email', message: 'A valid email address is required' });
  }
  if (!password) {
    details.push({ field: 'password', message: 'Password is required' });
  }

  if (details.length > 0) {
    throw createAuthError(400, 'VALIDATION_ERROR', 'Invalid login payload', details);
  }

  return { email, password };
}

function validateRoleUpdatePayload(body = {}) {
  const role = typeof body.role === 'string' ? body.role.trim().toLowerCase() : '';
  if (!VALID_ROLES.includes(role)) {
    throw createAuthError(400, 'VALIDATION_ERROR', `Role must be one of: ${VALID_ROLES.join(', ')}`);
  }
  return { role };
}

function validateStatusUpdatePayload(body = {}) {
  const raw = body.isActive !== undefined ? body.isActive : body.is_active;
  if (typeof raw !== 'boolean') {
    throw createAuthError(400, 'VALIDATION_ERROR', 'isActive boolean field is required');
  }
  return { isActive: raw };
}

function validateUuidParam(value, fieldName = 'id') {
  const raw = typeof value === 'string' ? value.trim() : '';
  if (!UUID_REGEX.test(raw)) {
    throw createAuthError(400, 'INVALID_UUID', `Invalid ${fieldName} format; expected UUID`);
  }
  return raw;
}

module.exports = {
  VALID_ROLES,
  PUBLIC_REGISTER_ROLES,
  createAuthError,
  normalizeEmail,
  validateUuidParam,
  validateRegisterPayload,
  validateLoginPayload,
  validateRoleUpdatePayload,
  validateStatusUpdatePayload
};
