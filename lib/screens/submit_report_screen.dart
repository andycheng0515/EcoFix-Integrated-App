import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/report_store.dart';
import '../models/ecofix_report.dart';
import '../services/api_service.dart';
import '../services/gps_service.dart';
import '../widgets/report_ui.dart';

typedef SubmitReportCallback =
Future<void> Function(EcoFixReport report);

class SubmitReportScreen extends StatefulWidget {
  const SubmitReportScreen({
    super.key,
    required this.onSubmit,
  });

  final SubmitReportCallback onSubmit;

  @override
  State<SubmitReportScreen> createState() =>
      _SubmitReportScreenState();
}

class _SubmitReportScreenState
    extends State<SubmitReportScreen> {
  final _formKey = GlobalKey<FormState>();

  final _description = TextEditingController();

  final _customCategoryController =
  TextEditingController();

  final _picker = ImagePicker();

  String? _category;
  XFile? _photo;

  double? _latitude;
  double? _longitude;

  bool _saving = false;
  bool _locating = false;
  bool _picking = false;
  bool _demoLocation = false;

  bool _submissionUncertain = false;

  EcoFixReport? _pendingDraft;

  String? _uploadMessage;
  String? _submissionMessage;

  int _formRevision = 0;

  bool get _isOtherIssue =>
      _category == otherIssueCategory;

  bool get _locked =>
      _saving ||
          _submissionUncertain ||
          _pendingDraft != null;

  @override
  void dispose() {
    _description.dispose();
    _customCategoryController.dispose();

    super.dispose();
  }

  // Update the selected community issue category.
  void _changeCategory(String? value) {
    if (_locked) return;

    setState(() {
      _category = value;

      if (value != otherIssueCategory) {
        _customCategoryController.clear();
      }

      _submissionMessage = null;
    });
  }

  // Select and validate a photo.
  Future<void> _chooseImage(
      ImageSource source,
      ) async {
    if (_locked || _picking) return;

    setState(() => _picking = true);

    try {
      final selected = await _picker.pickImage(
        source: source,
        maxWidth: 1400,
        imageQuality: 72,
      );

      if (!mounted ||
          selected == null ||
          _locked) {
        return;
      }

      await ApiService.prepareReportImage(
        selected.path,
      );

      if (!mounted || _locked) return;

      setState(() {
        _photo = selected;
      });
    } catch (error) {
      _message(
        error is ApiException
            ? error.message
            : 'Could not open camera/gallery.',
      );
    } finally {
      if (mounted) {
        setState(() => _picking = false);
      }
    }
  }

  // Allow the user to choose Camera or Gallery.
  void _showPhotoSource() {
    if (_locked || _picking) return;

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.only(
              bottom: 16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.camera_alt_outlined,
                  ),
                  title: const Text(
                    'Take a photo',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);

                    _chooseImage(
                      ImageSource.camera,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.photo_library_outlined,
                  ),
                  title: const Text(
                    'Choose from gallery',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);

                    _chooseImage(
                      ImageSource.gallery,
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Retrieve GPS through the centralised GPS service.
  Future<void> _getGps() async {
    if (_locked || _locating) return;

    setState(() {
      _locating = true;

      _latitude = null;
      _longitude = null;
      _demoLocation = false;
    });

    try {
      final position =
      await GpsService.getCurrentLocation();

      if (!mounted || _locked) return;

      setState(() {
        _latitude = position.latitude;
        _longitude = position.longitude;
        _demoLocation = false;
      });
    } on GpsException catch (error) {
      _message(error.message);
    } catch (_) {
      _message(
        'Unable to retrieve GPS location. '
            'Please try again.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _locating = false;
        });
      }
    }
  }

  // Select sample coordinates for academic testing.
  void _setDemoLocation() {
    if (_locked || _locating) return;

    setState(() {
      _latitude = 2.287;
      _longitude = 111.827;
      _demoLocation = true;
    });

    _message(
      'Sibu demonstration coordinates selected '
          '(not real GPS).',
    );
  }

  // Validate the selected issue category.
  String? _validateCategory(String? value) {
    if (value == null ||
        !issueCategories.contains(value)) {
      return 'Please select a community issue';
    }

    return null;
  }

  // Validate the custom issue name in real time.
  // Minimum 10, maximum 60 characters.
  String? _validateCustomCategory(String? value) {
    if (!_isOtherIssue) {
      return null;
    }

    final name = value?.trim() ?? '';

    if (name.isEmpty) {
      return 'Please specify the issue';
    }

    if (name.length < minCustomCategoryLength) {
      return 'Please enter at least '
          '$minCustomCategoryLength characters';
    }

    if (name.length > maxCustomCategoryLength) {
      return 'Please enter no more than '
          '$maxCustomCategoryLength characters';
    }

    if (!isValidCustomCategory(name)) {
      return 'Please enter a valid issue name '
          'on one line';
    }

    return null;
  }

  // Description is optional.
  // Only validate the maximum length.
  String? _validateDescription(String? value) {
    final description = value?.trim() ?? '';

    if (description.length > 400) {
      return 'Description must not exceed '
          '400 characters';
    }

    return null;
  }

  // Validate and prepare a new report.
  Future<void> _submit() async {
    if (_locked || _locating || _picking) {
      return;
    }

    FocusScope.of(context).unfocus();

    if (_formKey.currentState?.validate() != true) {
      return;
    }

    if (_latitude == null ||
        _longitude == null) {
      _message(
        'Please select your report location.',
      );

      return;
    }

    final category = _category;

    if (category == null ||
        !issueCategories.contains(category)) {
      _message(
        'Please select a valid community issue.',
      );

      return;
    }

    // Only Other Issues can have a custom name.
    final customCategory =
    category == otherIssueCategory
        ? _customCategoryController.text.trim()
        : null;

    if (category == otherIssueCategory &&
        !isValidCustomCategory(customCategory)) {
      _message(
        'Specify the issue using '
            '$minCustomCategoryLength to '
            '$maxCustomCategoryLength characters '
            'on one line.',
      );

      return;
    }

    final now = DateTime.now();

    final draft = EcoFixReport(
      id: 'EF-${now.microsecondsSinceEpoch}',
      category: category,
      customCategory: customCategory,

      // Empty description is allowed.
      description: _description.text.trim(),

      status: 'Pending',
      createdAt: now,
      latitude: _latitude,
      longitude: _longitude,
      imagePath: _photo?.path,
      isDemo: false,
    );

    await _send(draft);
  }

  // Retry only the photo of an existing report.
  Future<void> _retryPhoto() async {
    final draft = _pendingDraft;

    if (draft == null || _saving) return;

    await _send(draft);
  }

  // Finish the existing report without photo retry.
  Future<void> _finishWithoutRetry() async {
    final draft = _pendingDraft;

    if (draft == null || _saving) return;

    await _send(
      EcoFixReport(
        id: draft.id,
        category: draft.category,
        customCategory: draft.customCategory,
        description: draft.description,
        status: draft.status,
        createdAt: draft.createdAt,
        latitude: draft.latitude,
        longitude: draft.longitude,
        imagePath: null,
        imageUrl: draft.imageUrl,
        isDemo: draft.isDemo,
      ),
    );
  }

  // Submit a report or retry an existing photo.
  Future<void> _send(
      EcoFixReport draft,
      ) async {
    if (_saving || _submissionUncertain) {
      return;
    }

    setState(() {
      _saving = true;
      _submissionMessage = null;
    });

    try {
      await widget.onSubmit(draft);

      if (!mounted) return;

      // Reset only after confirmed completion.
      _formKey.currentState?.reset();

      _description.clear();
      _customCategoryController.clear();

      setState(() {
        _formRevision++;

        _category = null;
        _photo = null;

        _latitude = null;
        _longitude = null;

        _demoLocation = false;

        _submissionUncertain = false;

        _pendingDraft = null;
        _uploadMessage = null;
        _submissionMessage = null;
      });
    } on ReportImageUploadPending catch (error) {
      if (!mounted) return;

      setState(() {
        _pendingDraft = draft;
        _uploadMessage = error.toString();
        _submissionMessage = null;
      });

      _message(
        'Report saved. Photo upload not confirmed.',
      );
    } on ReportSubmissionUncertain {
      if (!mounted) return;

      const message =
          'Submission could not be confirmed. '
          'Your report may already have been saved. '
          'Check My Reports using an internet '
          'connection before taking further action. '
          'Do not submit the same report again.';

      setState(() {
        _submissionUncertain = true;
        _submissionMessage = message;
      });

      _message(
        'Submission not confirmed.',
      );
    } on ApiException catch (error) {
      if (!mounted) return;

      final String message;

      if (_pendingDraft != null) {
        message =
        'Report already saved. '
            'Photo operation could not be completed. '
            '${error.message}';

        setState(() {
          _uploadMessage = message;
        });
      } else if (error.wasNotSent) {
        message =
        'Request was not sent. '
            '${error.message}';

        setState(() {
          _submissionMessage = message;
        });
      } else if (error.wasRejected) {
        message =
        'Submission rejected. '
            '${error.message}';

        setState(() {
          _submissionMessage = message;
        });
      } else {
        message =
        '${error.message} '
            'Check your cloud reports before '
            'taking further action.';

        setState(() {
          _submissionUncertain = true;
          _submissionMessage = message;
        });
      }

      _message(message);
    } catch (_) {
      if (!mounted) return;

      if (_pendingDraft != null) {
        setState(() {
          _uploadMessage =
          'Report already saved. '
              'The photo operation could not '
              'be confirmed.';
        });

        _message(
          'Photo operation not confirmed.',
        );
      } else {
        const message =
            'An unexpected error occurred. '
            'The submission result is unknown. '
            'Check My Reports before submitting again.';

        setState(() {
          _submissionUncertain = true;
          _submissionMessage = message;
        });

        _message(message);
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  // Display a temporary notification.
  void _message(String text) {
    if (!mounted) return;

    final messenger =
    ScaffoldMessenger.of(context);

    messenger.hideCurrentSnackBar();

    messenger.showSnackBar(
      SnackBar(
        content: Text(text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        20,
        24,
        20,
        32,
      ),
      children: [
        // Page heading.
        const SectionHeading(
          'Report an issue',
          subtitle:
          'Help make Sibu cleaner, '
              'safer and better.',
        ),

        const SizedBox(height: 19),

        // Academic prototype notice.
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFE6F1E9),
            borderRadius:
            BorderRadius.circular(15),
          ),
          child: const Row(
            children: [
              Icon(
                Icons.info_outline,
                color: ecoGreen,
              ),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Reports are submitted to '
                      'the EcoFix cloud backend for '
                      'academic testing, not to the council.',
                  style: TextStyle(
                    fontSize: 12,
                    color: ecoDark,
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 23),

        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment:
            CrossAxisAlignment.start,
            children: [
              // Community Issue Category.
              const Text(
                'Issue category *',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                ),
              ),

              const SizedBox(height: 8),

              DropdownButtonFormField<String>(
                key: ValueKey(_formRevision),
                initialValue: _category,

                hint: const Text(
                  'Choose a community issue',
                ),

                isExpanded: true,
                menuMaxHeight: 350,

                decoration: const InputDecoration(
                  prefixIcon: Icon(
                    Icons.category_outlined,
                  ),
                ),

                items: issueCategories.map(
                      (item) => DropdownMenuItem<String>(
                    value: item,
                    child: Text(
                      item,
                      overflow:
                      TextOverflow.ellipsis,
                    ),
                  ),
                ).toList(),

                onChanged: _locked
                    ? null
                    : _changeCategory,

                validator: _validateCategory,
              ),

              // ==================================
              // Dynamic Other Issues Input
              // ==================================

              if (_isOtherIssue) ...[
                const SizedBox(height: 18),

                const Text(
                  'Specify the issue *',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 8),

                TextFormField(
                  key: ValueKey(
                    'custom-category-$_formRevision',
                  ),

                  controller:
                  _customCategoryController,

                  enabled: !_locked,

                  maxLines: 1,

                  maxLength: maxCustomCategoryLength,

                  // Real-time validation.
                  autovalidateMode:
                  AutovalidateMode.onUserInteraction,

                  textCapitalization:
                  TextCapitalization.sentences,

                  textInputAction:
                  TextInputAction.next,

                  decoration: const InputDecoration(
                    prefixIcon: Icon(
                      Icons.edit_outlined,
                    ),
                    hintText:
                    'e.g. Damaged road sign',
                  ),

                  validator:
                  _validateCustomCategory,
                ),

                const Text(
                  'Enter a specific issue name using '
                      '$minCustomCategoryLength to '
                      '$maxCustomCategoryLength characters.',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.black54,
                  ),
                ),
              ],

              const SizedBox(height: 18),

              // ==================================
              // Optional Report Description
              // ==================================

              const Text(
                'Description (optional)',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                ),
              ),

              const SizedBox(height: 8),

              TextFormField(
                controller: _description,

                enabled: !_locked,

                maxLines: 4,

                maxLength: 400,

                decoration: const InputDecoration(
                  hintText:
                  'Describe what happened '
                      'and where you saw it...',
                  alignLabelWithHint: true,
                ),

                // Empty descriptions are valid.
                validator: _validateDescription,
              ),

              const SizedBox(height: 13),

              // ==================================
              // Optional Report Photo
              // ==================================

              const Text(
                'Add a photo (optional)',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                ),
              ),

              const SizedBox(height: 8),

              InkWell(
                borderRadius:
                BorderRadius.circular(15),

                onTap: _locked || _picking
                    ? null
                    : _showPhotoSource,

                child: Container(
                  width: double.infinity,
                  height: 148,

                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius:
                    BorderRadius.circular(15),
                    border: Border.all(
                      color:
                      const Color(0xFFB7D4C1),
                    ),
                  ),

                  child: _picking
                      ? const Center(
                    child:
                    CircularProgressIndicator(),
                  )
                      : _photo == null
                      ? const Column(
                    mainAxisAlignment:
                    MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.add_a_photo_outlined,
                        size: 32,
                        color: ecoGreen,
                      ),
                      SizedBox(height: 9),
                      Text(
                        'Tap to take or '
                            'choose a photo',
                        style: TextStyle(
                          fontWeight:
                          FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'JPEG, PNG or WebP '
                            '- maximum 5 MB',
                        textAlign:
                        TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  )
                      : ClipRRect(
                    borderRadius:
                    BorderRadius.circular(
                      15,
                    ),
                    child: Image.file(
                      File(_photo!.path),
                      fit: BoxFit.cover,
                      errorBuilder: (
                          context,
                          error,
                          stackTrace,
                          ) =>
                      const Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: ecoGreen,
                          size: 32,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // Remove selected photo.
              if (_photo != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _locked || _picking
                        ? null
                        : () {
                      setState(() {
                        _photo = null;
                      });
                    },
                    child: const Text(
                      'Remove photo',
                    ),
                  ),
                ),

              const SizedBox(height: 20),

              // ==================================
              // Report Location
              // ==================================

              const Text(
                'Report location *',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                ),
              ),

              const SizedBox(height: 8),

              Container(
                padding: const EdgeInsets.all(15),

                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius:
                  BorderRadius.circular(15),
                  border: Border.all(
                    color:
                    const Color(0xFFDCE6DF),
                  ),
                ),

                child: Row(
                  children: [
                    const Icon(
                      Icons.location_on_outlined,
                      color: ecoGreen,
                      size: 25,
                    ),

                    const SizedBox(width: 10),

                    Expanded(
                      child: Column(
                        crossAxisAlignment:
                        CrossAxisAlignment.start,
                        children: [
                          Text(
                            _locating
                                ? 'Retrieving GPS location...'
                                : _latitude == null ||
                                _longitude == null
                                ? 'No location selected'
                                : '${_latitude!.toStringAsFixed(5)}, '
                                '${_longitude!.toStringAsFixed(5)}',

                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),

                          if (_demoLocation)
                            const Text(
                              'Demo coordinates - '
                                  'not device GPS',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.orange,
                              ),
                            ),
                        ],
                      ),
                    ),

                    TextButton.icon(
                      onPressed: _locked || _locating
                          ? null
                          : _getGps,

                      icon: _locating
                          ? const SizedBox(
                        width: 13,
                        height: 13,
                        child:
                        CircularProgressIndicator(
                          strokeWidth: 2,
                        ),
                      )
                          : const Icon(
                        Icons.my_location,
                        size: 17,
                      ),

                      label: const Text('GPS'),
                    ),
                  ],
                ),
              ),

              // Sample location for demonstration.
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _locked || _locating
                      ? null
                      : _setDemoLocation,
                  child: const Text(
                    'Use Sibu sample coordinates',
                  ),
                ),
              ),

              const SizedBox(height: 16),

              // Unknown submission result.
              if (_submissionUncertain) ...[
                _warning(
                  _submissionMessage ??
                      'Submission could not '
                          'be confirmed.',
                ),

                const SizedBox(height: 8),

                const Text(
                  'Open the Reports tab and refresh '
                      'using an internet connection. '
                      'Do not submit the same report '
                      'again simply because it is not listed.',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.black54,
                  ),
                ),

                const SizedBox(height: 12),
              ],

              // Request not sent or explicitly rejected.
              if (!_submissionUncertain &&
                  _pendingDraft == null &&
                  _submissionMessage != null) ...[
                _warning(
                  _submissionMessage!,
                ),

                const SizedBox(height: 12),
              ],

              // Report saved but photo upload pending.
              if (_pendingDraft != null) ...[
                _warning(
                  _uploadMessage ??
                      'Report saved. '
                          'Photo upload not confirmed.',
                ),

                const SizedBox(height: 8),

                const Text(
                  'Retry checks the existing cloud report first. '
                      'If a photo is already attached, '
                      'another upload will be skipped. '
                      'Do not submit a new report.',
                  style: TextStyle(
                    fontSize: 12,
                  ),
                ),

                const SizedBox(height: 10),
              ],

              // Submit or retry button.
              ElevatedButton.icon(
                onPressed: _saving ||
                    _locating ||
                    _picking ||
                    _submissionUncertain
                    ? null
                    : _pendingDraft != null
                    ? _retryPhoto
                    : _submit,

                icon: _saving
                    ? const SizedBox(
                  width: 17,
                  height: 17,
                  child:
                  CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                )
                    : Icon(
                  _pendingDraft != null
                      ? Icons.refresh
                      : Icons.send_outlined,
                ),

                label: Text(
                  _saving
                      ? (
                      _pendingDraft != null
                          ? 'Uploading photo...'
                          : 'Submitting...'
                  )
                      : _submissionUncertain
                      ? 'Check submission first'
                      : _pendingDraft != null
                      ? 'Retry photo upload'
                      : 'Submit report',
                ),
              ),

              // Finish without another photo upload.
              if (_pendingDraft != null)
                TextButton(
                  onPressed: _saving
                      ? null
                      : _finishWithoutRetry,
                  child: const Text(
                    'Finish without retrying photo',
                  ),
                ),

              const SizedBox(height: 10),

              const Center(
                child: Text(
                  'Reports and optional photos '
                      'are submitted securely '
                      'to the EcoFix backend.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.black54,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // Persistent warning displayed inside the form.
  Widget _warning(String message) {
    return Container(
      width: double.infinity,

      padding: const EdgeInsets.all(13),

      decoration: BoxDecoration(
        color: const Color(0xFFFFF1CC),
        borderRadius:
        BorderRadius.circular(12),
      ),

      child: Text(
        message,
        style: const TextStyle(
          fontSize: 12,
          color: Color(0xFF8F5A00),
        ),
      ),
    );
  }
}