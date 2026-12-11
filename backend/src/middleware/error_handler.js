function errorHandler(err, req, res, next) {
  const statusCode = err.statusCode || 500;
  const isServerError = statusCode >= 500;
  const safeMessage = isServerError
    ? 'An internal server error occurred'
    : (err.message || 'Request failed');

  const response = {
    error: {
      code: isServerError ? 'INTERNAL_SERVER_ERROR' : (err.code || 'REQUEST_ERROR'),
      message: safeMessage,
      timestamp: new Date().toISOString(),
      details: isServerError ? [] : (err.details || [])
    }
  };

  if (process.env.NODE_ENV !== 'test') {
    console.error(`[ERROR] ${req.method} ${req.originalUrl} -> ${statusCode}: ${err.message}`);
  }

  res.status(statusCode).json(response);
}

module.exports = errorHandler;
