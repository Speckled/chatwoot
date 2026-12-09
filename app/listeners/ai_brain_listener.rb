class AiBrainListener < BaseListener
  def message_created(event)
    message = extract_message_and_account(event)[0]
    # A message from either side means the person's chat is alive again: its inactivity prompt goes, and the backend starts
    # its 30 minutes again from this message.
    message.conversation.ai_brain_conversation&.show_inactivity_prompt!(nil) if (message.incoming? || message.outgoing?) && !message.private?
    turn_job(message)&.perform_later(message.id)
  end

  # Opening a conversation the bot still owns means a receptionist took it over. The bot's own handoffs mark it human
  # before opening it.
  def conversation_opened(event)
    conversation = extract_conversation_and_account(event)[0]
    return unless conversation.ai_brain_session?

    taken_over = conversation.with_lock do
      state = conversation.ai_brain_conversation || conversation.build_ai_brain_conversation(account: conversation.account)
      next false unless conversation.open? && (state.new_record? || state.bot?)

      state.update!(state: 'human')
    end
    AiBrain::SessionHandoffJob.perform_later(conversation.id, 'Taken over by a receptionist') if taken_over
  end

  def conversation_resolved(event)
    conversation = extract_conversation_and_account(event)[0]
    return unless conversation.ai_brain_session?

    AiBrain::SessionEndJob.perform_later(conversation.id)
  end

  private

  # A staff member writing in their staff conversation, or in their own conversation in the internal staff inbox, talks to
  # the staff agent; patients talk to the patient agent.
  def turn_job(message)
    if AiBrain::StaffInboxJob.handles?(message)
      AiBrain::StaffInboxJob
    elsif AiBrain::StaffConversationJob.handles?(message)
      AiBrain::StaffConversationJob
    elsif eligible?(message)
      AiBrain::ResponseJob
    end
  end

  def eligible?(message)
    message.incoming? && message.notifiable? && message.text? && message.inbox.ai_brain_active? && message.conversation.pending? &&
      message.conversation.ai_brain_bot_owned?
  end
end
