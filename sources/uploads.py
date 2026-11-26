"""Ingress limit for uploads (S02R-03; FC-02.01 size <= 20 MiB).

First handler in FILE_UPLOAD_HANDLERS. It counts file bytes as they arrive and passes
nothing on beyond TFAI_UPLOAD_MAX_BYTES, so the memory and temporary-file handlers never
spool more than the cap; a declared Content-Length far above the cap drops all file data
from the start. It flags the request; the upload view refuses E-FMT-SIZE before using any
file. Form fields (including the CSRF token) are still parsed normally.
"""
from django.conf import settings
from django.core.files.uploadhandler import FileUploadHandler

FORM_OVERHEAD = 64 * 1024  # multipart framing and ordinary form fields


class LimitedUploadHandler(FileUploadHandler):
    def __init__(self, request=None):
        super().__init__(request)
        self.limit = settings.TFAI_UPLOAD_MAX_BYTES
        self.received = 0
        self.over = False

    def _flag(self):
        self.over = True
        if self.request is not None:
            self.request.tfai_upload_over_limit = True

    def handle_raw_input(self, input_data, META, content_length, boundary, encoding=None):
        if content_length and content_length > self.limit + FORM_OVERHEAD:
            self._flag()
        return None

    def receive_data_chunk(self, raw_data, start):
        if self.over:
            return None
        self.received += len(raw_data)  # all files of the request together
        if self.received > self.limit:
            self._flag()
            return None
        return raw_data

    def file_complete(self, file_size):
        return None  # the next handler builds the file object (never beyond the cap)
