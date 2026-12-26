FROM node:24-alpine

WORKDIR /app

COPY ocr_proxy.mjs ./

ENV NODE_ENV=production
ENV OCR_HOST=0.0.0.0
ENV PORT=8080

USER node

EXPOSE 8080

CMD ["node", "ocr_proxy.mjs"]
